import AppKit
import Foundation
import SwiftUI

struct CatalogEntry: Identifiable {
    enum State { case notAdded, added(page: Int, folder: String?), missing(page: Int, folder: String?) }
    var app: CatalogApp
    var state: State
    var id: String { app.bundleID }
}

struct Notice: Identifiable {
    var title: String
    var message: String
    var id = UUID()
}

@MainActor
final class EditorStore: ObservableObject {
    @Published var layout: LaunchpadLayout?
    @Published var catalog: [CatalogApp] = []
    @Published var backups: [BackupRecord] = []
    @Published var currentPage = 0
    @Published var pageTransitionDirection = 1
    @Published var catalogFilter: CatalogFilter = .notAdded
    @Published var searchText = ""
    @Published var isLoading = true
    @Published var isBusy = false
    @Published var isDirty = false
    @Published var statusText = ""
    @Published var notice: Notice?
    @Published var folderSelection: FolderSelection?
    @Published var restoreRequest: RestoreRequest?
    @Published var showBackupsSheet = false
    @Published var showApplySheet = false
    @Published var showLanguagePicker = false
    @Published var createBackupBeforeApply = true
    @Published var showComponents = false
    @Published var activeNodeDrag: LayoutDragItem?
    @Published var nodeDropPreview: NodeDropPreview?
    @Published var pageDropTarget: Int?
    @Published private(set) var folderDragSource: FolderDragSource?
    @Published var language: String {
        didSet {
            UserDefaults.standard.set(language, forKey: "interface-language")
            UserDefaults.standard.set(true, forKey: "interface-language-chosen")
        }
    }

    private var client: APIClient?
    private var undoStack: [Data] = []
    private var redoStack: [Data] = []
    private var baselineData: Data?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var folderOpenTask: Task<Void, Never>?
    private var previewClearTask: Task<Void, Never>?
    private var folderDragOutTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        language = defaults.string(forKey: "interface-language") ?? "en"
        showLanguagePicker = !defaults.bool(forKey: "interface-language-chosen")
        statusText = language == "zh" ? "正在连接原生数据库…" : "Connecting to the native database…"
        // Dirty-state snapshots are compared byte-for-byte. Stable key ordering prevents
        // two identical layouts from being reported as different after re-encoding.
        encoder.outputFormatting = [.sortedKeys]
    }

    var isChinese: Bool { language == "zh" }
    var canUndo: Bool { !undoStack.isEmpty && !isBusy }
    var canRedo: Bool { !redoStack.isEmpty && !isBusy }
    var pageCapacity: Int { 35 }
    var databasePath: String { layout?.databasePath ?? "" }
    var overCapacityPages: [(page: Int, count: Int)] {
        guard let layout else { return [] }
        return layout.pages.enumerated().compactMap { index, page in
            page.count > pageCapacity ? (index, page.count) : nil
        }
    }
    var hasLayoutRuleViolations: Bool { !overCapacityPages.isEmpty }

    func text(_ english: String, _ chinese: String) -> String { isChinese ? chinese : english }

    func load() async {
        isLoading = true
        guard let baseURL = await BackendManager.shared.start() else {
            isLoading = false
            notice = Notice(title: text("Unable to Start", "无法启动"),
                            message: BackendManager.shared.startupError ?? text("Unknown startup error", "未知启动错误"))
            return
        }
        do {
            let api = APIClient(baseURL: baseURL, token: BackendManager.shared.token)
            client = api
            async let loadedLayout: LaunchpadLayout = api.get("api/layout")
            async let loadedCatalog: CatalogResponse = api.get("api/catalog")
            async let loadedBackups: BackupsResponse = api.get("api/backups")
            layout = try await loadedLayout
            catalog = try await loadedCatalog.apps.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            backups = try await loadedBackups.backups.sorted(by: backupNewestFirst)
            currentPage = min(currentPage, max(0, (layout?.pages.count ?? 1) - 1))
            undoStack.removeAll()
            redoStack.removeAll()
            baselineData = layout.flatMap { try? encoder.encode($0) }
            updateDirtyState()
            statusText = text("Native database loaded", "原生数据库已加载")
        } catch {
            noticeError(error)
            statusText = text("Unable to load database", "数据库加载失败")
        }
        isLoading = false
    }

    func iconURL(for bundleID: String) -> URL? { client?.iconURL(bundleID: bundleID) }

    var installedIDs: Set<String> { Set(catalog.map(\.bundleID)) }

    var locations: [String: (page: Int, folder: String?)] {
        guard let layout else { return [:] }
        var result: [String: (Int, String?)] = [:]
        for (pageIndex, page) in layout.pages.enumerated() {
            for node in page {
                switch node {
                case .app(let app): result[app.bundleID] = (pageIndex, nil)
                case .folder(let folder):
                    for app in folder.apps { result[app.bundleID] = (pageIndex, folder.name) }
                }
            }
        }
        return result
    }

    var catalogEntries: [CatalogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let knownLocations = locations
        let visibleCatalog = catalog.filter { app in
            showComponents || (!app.nested && !app.component && !app.background && app.sourceKey != "otherLocation")
        }
        var entries: [CatalogEntry] = visibleCatalog.compactMap { app in
            let state: CatalogEntry.State
            if let location = knownLocations[app.bundleID] {
                state = .added(page: location.page, folder: location.folder)
            } else {
                state = .notAdded
            }
            switch catalogFilter {
            case .notAdded: if case .notAdded = state {} else { return nil }
            case .added: if case .added = state {} else { return nil }
            case .missing: return nil
            case .all: break
            }
            return CatalogEntry(app: app, state: state)
        }
        if catalogFilter == .missing || catalogFilter == .all {
            let installed = installedIDs
            for (bundleID, location) in knownLocations where !installed.contains(bundleID) {
                let title = layoutApp(bundleID)?.title ?? bundleID
                let missing = CatalogApp(bundleID: bundleID, title: title, version: "", path: "", nested: false,
                                         component: false, background: false, sourceKey: "missing", source: "")
                entries.append(CatalogEntry(app: missing, state: .missing(page: location.page, folder: location.folder)))
            }
        }
        if !query.isEmpty {
            entries = entries.filter {
                $0.app.title.localizedCaseInsensitiveContains(query) ||
                $0.app.bundleID.localizedCaseInsensitiveContains(query)
            }
        }
        return entries.sorted { $0.app.title.localizedStandardCompare($1.app.title) == .orderedAscending }
    }

    private func layoutApp(_ bundleID: String) -> AppNode? {
        layout?.pages.lazy.flatMap { $0 }.lazy.flatMap(\.apps).first { $0.bundleID == bundleID }
    }

    func missingCount(in node: LayoutNode) -> Int {
        let installed = installedIDs
        return node.apps.filter { !installed.contains($0.bundleID) }.count
    }

    func addCatalogApp(_ app: CatalogApp) {
        guard locations[app.bundleID] == nil else { return }
        mutate {
            guard var value = layout else { return }
            let target = min(currentPage, value.pages.count - 1)
            value.pages[target].append(.app(AppNode(bundleID: app.bundleID, title: app.title, version: app.version)))
            layout = value
            currentPage = target
        }
        if let count = layout?.pages[currentPage].count, count > pageCapacity {
            statusText = text("Added \(app.title) · Page is over capacity",
                              "已添加 \(app.title) · 当前页已超出容量")
        } else {
            statusText = text("Added \(app.title)", "已添加 \(app.title)")
        }
    }

    func requestApply() {
        guard !hasLayoutRuleViolations else {
            let details = overCapacityPages.map { page, count in
                text("Page \(page + 1): \(count)/\(pageCapacity), remove or move \(count - pageCapacity)",
                     "第 \(page + 1) 页：\(count)/\(pageCapacity)，请移走或删除 \(count - pageCapacity) 个")
            }.joined(separator: "\n")
            notice = Notice(
                title: text("Layout Rules Not Met", "布局不符合规则"),
                message: text("Each page can contain at most 35 positions. Fix the red pages before applying.\n\n",
                              "每页最多只能有 35 个位置，请先调整所有红色页面。\n\n") + details
            )
            return
        }
        showApplySheet = true
    }

    func removeBundleID(_ bundleID: String) {
        mutate {
            guard var value = layout else { return }
            for pageIndex in value.pages.indices {
                value.pages[pageIndex].removeAll {
                    if case .app(let app) = $0 { return app.bundleID == bundleID }
                    return false
                }
                for itemIndex in value.pages[pageIndex].indices {
                    if case .folder(var folder) = value.pages[pageIndex][itemIndex] {
                        folder.pages = [folder.apps.filter { $0.bundleID != bundleID }]
                        value.pages[pageIndex][itemIndex] = .folder(folder)
                    }
                }
            }
            layout = value
        }
        statusText = text("Removed from layout", "已从布局移除")
    }

    func removeNode(page: Int, index: Int) {
        mutate {
            guard var value = layout, value.pages.indices.contains(page), value.pages[page].indices.contains(index) else { return }
            value.pages[page].remove(at: index)
            layout = value
        }
    }

    func moveNode(_ drag: LayoutDragItem, toPage targetPage: Int, before targetIndex: Int? = nil) {
        guard var value = layout,
              value.pages.indices.contains(drag.page), value.pages[drag.page].indices.contains(drag.index),
              value.pages.indices.contains(targetPage) else { return }
        saveUndo()
        let node = value.pages[drag.page].remove(at: drag.index)
        var destination = targetIndex ?? value.pages[targetPage].count
        if drag.page == targetPage, let targetIndex, drag.index < targetIndex { destination -= 1 }
        destination = max(0, min(destination, value.pages[targetPage].count))
        value.pages[targetPage].insert(node, at: destination)
        layout = value
        pageTransitionDirection = targetPage >= currentPage ? 1 : -1
        currentPage = targetPage
        finishMutation()
        statusText = text("Layout order updated", "布局顺序已更新")
    }

    func beginNodeDrag(_ drag: LayoutDragItem) {
        folderOpenTask?.cancel()
        activeNodeDrag = drag
        nodeDropPreview = nil
    }

    func updateNodeDropPreview(page: Int, index: Int, mode: NodeDropMode) {
        previewClearTask?.cancel()
        guard let drag = activeNodeDrag,
              !(drag.page == page && drag.index == index) else {
            nodeDropPreview = nil
            folderOpenTask?.cancel()
            return
        }
        let preview = NodeDropPreview(page: page, index: index, mode: mode)
        let changed = nodeDropPreview != preview
        if changed {
            withAnimation(.snappy(duration: 0.18)) { nodeDropPreview = preview }
        }
        if mode == .combine, isFolder(page: page, index: index) {
            if changed { scheduleFolderOpen(page: page, index: index, preview: preview) }
        } else {
            folderOpenTask?.cancel()
        }
    }

    func clearNodeDropPreview(endDrag: Bool = false) {
        folderOpenTask?.cancel()
        previewClearTask?.cancel()
        withAnimation(.snappy(duration: 0.18)) { nodeDropPreview = nil }
        if endDrag { activeNodeDrag = nil }
    }

    func deferClearNodeDropPreview(_ expected: NodeDropPreview) {
        previewClearTask?.cancel()
        previewClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self, self.nodeDropPreview == expected else { return }
            self.clearNodeDropPreview()
        }
    }

    func canCombine(_ drag: LayoutDragItem, page: Int, index: Int) -> Bool {
        guard let layout,
              drag.page >= 0,
              layout.pages.indices.contains(drag.page),
              layout.pages[drag.page].indices.contains(drag.index),
              layout.pages.indices.contains(page),
              layout.pages[page].indices.contains(index),
              case .app = layout.pages[drag.page][drag.index] else { return false }
        switch layout.pages[page][index] {
        case .app, .folder: return true
        }
    }

    func performNodeDrop(page: Int, index: Int, mode: NodeDropMode) -> Bool {
        guard let drag = activeNodeDrag else { return false }
        defer { clearNodeDropPreview(endDrag: true) }
        switch mode {
        case .combine:
            guard canCombine(drag, page: page, index: index) else { return false }
            dropNode(drag, onPage: page, targetIndex: index, combineApps: true)
        case .insertBefore:
            moveNode(drag, toPage: page, before: index)
        case .insertAfter:
            moveNode(drag, toPage: page, before: index + 1)
        }
        return true
    }

    func dropNode(_ drag: LayoutDragItem, onPage targetPage: Int, targetIndex: Int, combineApps: Bool) {
        guard var value = layout,
              value.pages.indices.contains(drag.page), value.pages[drag.page].indices.contains(drag.index),
              value.pages.indices.contains(targetPage), value.pages[targetPage].indices.contains(targetIndex),
              !(drag.page == targetPage && drag.index == targetIndex) else { return }

        let source = value.pages[drag.page][drag.index]
        let target = value.pages[targetPage][targetIndex]
        let canAddToFolder: Bool = {
            if case .app = source, case .folder = target { return true }
            return false
        }()
        let canCreateFolder: Bool = {
            if combineApps, case .app = source, case .app = target { return true }
            return false
        }()
        guard canAddToFolder || canCreateFolder else {
            moveNode(drag, toPage: targetPage, before: targetIndex)
            return
        }

        saveUndo()
        let moved = value.pages[drag.page].remove(at: drag.index)
        var adjustedTarget = targetIndex
        if drag.page == targetPage && drag.index < targetIndex { adjustedTarget -= 1 }
        guard value.pages[targetPage].indices.contains(adjustedTarget), case .app(let movedApp) = moved else {
            undoStack.removeLast(); return
        }
        switch value.pages[targetPage][adjustedTarget] {
        case .folder(var folder):
            var apps = folder.apps
            apps.append(movedApp)
            folder.pages = [apps]
            value.pages[targetPage][adjustedTarget] = .folder(folder)
        case .app(let targetApp):
            value.pages[targetPage][adjustedTarget] = .folder(FolderNode(
                name: text("New Folder", "新建文件夹"), pages: [[targetApp, movedApp]]
            ))
        }
        layout = value
        currentPage = targetPage
        finishMutation()
        if canAddToFolder || canCreateFolder {
            openFolder(page: targetPage, index: adjustedTarget)
        }
        statusText = canCreateFolder ? text("Folder created", "文件夹已创建") : text("App added to folder", "应用已加入文件夹")
    }

    func addPage() {
        mutate {
            guard var value = layout, value.pages.count < 50 else { return }
            value.pages.append([])
            layout = value
            pageTransitionDirection = 1
            currentPage = value.pages.count - 1
        }
    }

    func switchPage(by offset: Int) {
        guard let layout, !layout.pages.isEmpty else { return }
        let destination = max(0, min(currentPage + offset, layout.pages.count - 1))
        selectPage(destination)
    }

    func selectPage(_ destination: Int) {
        guard let layout, layout.pages.indices.contains(destination), destination != currentPage else { return }
        pageTransitionDirection = destination > currentPage ? 1 : -1
        withAnimation(.snappy(duration: 0.3, extraBounce: 0.04)) { currentPage = destination }
        statusText = text("Page \(destination + 1)", "第 \(destination + 1) 页")
    }

    func movePage(from source: Int, toInsertionIndex requestedIndex: Int) {
        guard var value = layout,
              value.pages.indices.contains(source),
              (0...value.pages.count).contains(requestedIndex) else { return }
        var destination = requestedIndex
        if source < destination { destination -= 1 }
        destination = max(0, min(destination, value.pages.count - 1))
        guard destination != source else { pageDropTarget = nil; return }

        saveUndo()
        let selected = currentPage
        let page = value.pages.remove(at: source)
        value.pages.insert(page, at: destination)
        layout = value
        if selected == source {
            currentPage = destination
        } else if source < selected && destination >= selected {
            currentPage = selected - 1
        } else if source > selected && destination <= selected {
            currentPage = selected + 1
        }
        pageDropTarget = nil
        finishMutation()
        statusText = text("Page order updated", "页面顺序已更新")
    }

    func deleteCurrentPage() {
        guard var value = layout, value.pages.count > 1 else { return }
        guard value.pages[currentPage].isEmpty else {
            notice = Notice(title: text("Page Is Not Empty", "页面不为空"),
                            message: text("Move its items to another page before deleting it.", "请先把页面中的项目移到其他页面。"))
            return
        }
        saveUndo()
        value.pages.remove(at: currentPage)
        layout = value
        currentPage = min(currentPage, value.pages.count - 1)
        finishMutation()
    }

    func cleanMissingOnCurrentPage() {
        let installed = installedIDs
        mutate {
            guard var value = layout, value.pages.indices.contains(currentPage) else { return }
            value.pages[currentPage] = value.pages[currentPage].compactMap { node in
                switch node {
                case .app(let app): return installed.contains(app.bundleID) ? node : nil
                case .folder(var folder):
                    folder.pages = [folder.apps.filter { installed.contains($0.bundleID) }]
                    return folder.apps.isEmpty ? nil : .folder(folder)
                }
            }
            layout = value
        }
    }

    func updateFolder(page: Int, index: Int, _ change: (inout FolderNode) -> Void) {
        mutate {
            guard var value = layout, value.pages.indices.contains(page), value.pages[page].indices.contains(index),
                  case .folder(var folder) = value.pages[page][index] else { return }
            change(&folder)
            value.pages[page][index] = .folder(folder)
            layout = value
        }
    }

    func moveOutOfFolder(page: Int, index: Int, bundleID: String) {
        mutate {
            guard var value = layout, value.pages.indices.contains(page), value.pages[page].indices.contains(index),
                  case .folder(var folder) = value.pages[page][index],
                  let app = folder.apps.first(where: { $0.bundleID == bundleID }) else { return }
            folder.pages = [folder.apps.filter { $0.bundleID != bundleID }]
            if folder.apps.isEmpty { value.pages[page].remove(at: index) }
            else { value.pages[page][index] = .folder(folder) }
            value.pages[page].append(.app(app))
            layout = value
        }
    }

    func reorderFolder(page: Int, index: Int, from: Int, to: Int) {
        updateFolder(page: page, index: index) { folder in
            var apps = folder.apps
            guard apps.indices.contains(from) else { return }
            let app = apps.remove(at: from)
            let destination = max(0, min(to > from ? to - 1 : to, apps.count))
            apps.insert(app, at: destination)
            folder.pages = [apps]
        }
    }

    func moveNodeIntoFolder(_ drag: LayoutDragItem, selection: FolderSelection, at requestedIndex: Int) -> Bool {
        guard drag.page >= 0, var value = layout,
              value.pages.indices.contains(drag.page),
              value.pages[drag.page].indices.contains(drag.index),
              value.pages.indices.contains(selection.page),
              value.pages[selection.page].indices.contains(selection.index),
              case .app = value.pages[drag.page][drag.index] else { return false }

        saveUndo()
        let moved = value.pages[drag.page].remove(at: drag.index)
        var folderIndex = selection.index
        if drag.page == selection.page && drag.index < selection.index { folderIndex -= 1 }
        guard value.pages[selection.page].indices.contains(folderIndex),
              case .folder(var folder) = value.pages[selection.page][folderIndex],
              case .app(let app) = moved else {
            undoStack.removeLast()
            return false
        }
        var apps = folder.apps
        apps.insert(app, at: max(0, min(requestedIndex, apps.count)))
        folder.pages = [apps]
        value.pages[selection.page][folderIndex] = .folder(folder)
        layout = value
        folderSelection = FolderSelection(page: selection.page, index: folderIndex)
        activeNodeDrag = nil
        nodeDropPreview = nil
        finishMutation()
        statusText = text("App added to folder", "应用已加入文件夹")
        return true
    }

    func beginFolderDrag(selection: FolderSelection, index: Int) {
        folderDragOutTask?.cancel()
        folderDragSource = FolderDragSource(selection: selection, index: index)
        activeNodeDrag = nil
        nodeDropPreview = nil
    }

    func finishFolderDrag() {
        folderDragOutTask?.cancel()
        folderDragOutTask = nil
        folderDragSource = nil
    }

    func handleFolderBackdropHover() {
        nodeDropPreview = nil
        guard folderDragSource != nil, folderDragOutTask == nil else { return }
        folderDragOutTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled, let self else { return }
            self.folderDragOutTask = nil
            _ = self.extractFolderDragToPage()
        }
    }

    func cancelFolderBackdropHover() {
        folderDragOutTask?.cancel()
        folderDragOutTask = nil
    }

    @discardableResult
    func extractFolderDragToPage() -> Bool {
        guard let source = folderDragSource, var value = layout,
              value.pages.indices.contains(source.selection.page),
              value.pages[source.selection.page].indices.contains(source.selection.index),
              case .folder(var folder) = value.pages[source.selection.page][source.selection.index],
              folder.apps.indices.contains(source.index) else { return false }

        saveUndo()
        let app = folder.apps[source.index]
        var apps = folder.apps
        apps.remove(at: source.index)
        folder.pages = [apps]
        if apps.isEmpty {
            value.pages[source.selection.page].remove(at: source.selection.index)
        } else {
            value.pages[source.selection.page][source.selection.index] = .folder(folder)
        }
        let destination = value.pages[source.selection.page].count
        value.pages[source.selection.page].append(.app(app))
        layout = value
        pageTransitionDirection = source.selection.page >= currentPage ? 1 : -1
        currentPage = source.selection.page
        activeNodeDrag = LayoutDragItem(page: source.selection.page, index: destination)
        folderDragSource = nil
        folderDragOutTask?.cancel()
        folderDragOutTask = nil
        withAnimation(.snappy(duration: 0.25)) { folderSelection = nil }
        finishMutation()
        statusText = text("App moved out of folder — choose its position",
                          "应用已移出文件夹，请继续选择位置")
        return true
    }

    func openFolder(page: Int, index: Int) {
        guard isFolder(page: page, index: index) else { return }
        withAnimation(.snappy(duration: 0.28, extraBounce: 0.08)) {
            folderSelection = FolderSelection(page: page, index: index)
            nodeDropPreview = nil
        }
    }

    func closeFolder() {
        finishFolderDrag()
        withAnimation(.snappy(duration: 0.24)) { folderSelection = nil }
    }

    private func isFolder(page: Int, index: Int) -> Bool {
        guard let layout, layout.pages.indices.contains(page),
              layout.pages[page].indices.contains(index),
              case .folder = layout.pages[page][index] else { return false }
        return true
    }

    private func scheduleFolderOpen(page: Int, index: Int, preview: NodeDropPreview) {
        folderOpenTask?.cancel()
        folderOpenTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self,
                  self.nodeDropPreview == preview,
                  self.activeNodeDrag != nil else { return }
            self.openFolder(page: page, index: index)
        }
    }

    func undo() {
        guard let data = undoStack.popLast(), let current = layout.flatMap({ try? encoder.encode($0) }),
              let restored = try? decoder.decode(LaunchpadLayout.self, from: data) else { return }
        redoStack.append(current)
        layout = restored
        currentPage = min(currentPage, restored.pages.count - 1)
        updateDirtyState()
        statusText = text("Last change undone", "已撤销上一步更改")
        objectWillChange.send()
    }

    func redo() {
        guard let data = redoStack.popLast(), let current = layout.flatMap({ try? encoder.encode($0) }),
              let restored = try? decoder.decode(LaunchpadLayout.self, from: data) else { return }
        undoStack.append(current)
        layout = restored
        currentPage = min(currentPage, restored.pages.count - 1)
        updateDirtyState()
        statusText = text("Change restored", "已重做更改")
        objectWillChange.send()
    }

    private func mutate(_ change: () -> Void) {
        saveUndo()
        change()
        finishMutation()
    }

    private func saveUndo() {
        guard let layout, let data = try? encoder.encode(layout) else { return }
        undoStack.append(data)
        if undoStack.count > 80 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func finishMutation() {
        updateDirtyState()
        objectWillChange.send()
    }

    private func updateDirtyState() {
        let current = layout.flatMap { try? encoder.encode($0) }
        isDirty = current != baselineData
    }

    func refreshCatalog() async {
        guard let client else { return }
        isBusy = true
        do {
            let response: CatalogResponse = try await client.get("api/catalog?refresh=1")
            catalog = response.apps.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            statusText = text("Found \(catalog.count) installed apps", "已扫描到 \(catalog.count) 个应用")
        } catch { noticeError(error) }
        isBusy = false
    }

    func createBackup() async {
        guard let client else { return }
        isBusy = true
        do {
            let _: MutationResponse = try await client.post("api/backup", body: EmptyBody())
            await refreshBackups()
            statusText = text("Backup created", "备份已创建")
        } catch { noticeError(error) }
        isBusy = false
    }

    func refreshBackups() async {
        guard let client else { return }
        do {
            let response: BackupsResponse = try await client.get("api/backups")
            backups = response.backups.sorted(by: backupNewestFirst)
        } catch { noticeError(error) }
    }

    func deleteBackup(_ backup: BackupRecord) async {
        guard let client else { return }
        isBusy = true
        do {
            let _: MutationResponse = try await client.post("api/delete-backup", body: BackupNameBody(name: backup.name))
            await refreshBackups()
        } catch { noticeError(error) }
        isBusy = false
    }

    func renameBackup(_ backup: BackupRecord, to newName: String) async -> Bool {
        guard let client else { return false }
        isBusy = true
        do {
            let _: MutationResponse = try await client.post("api/rename-backup", body: RenameBackupBody(
                name: backup.name, newName: newName
            ))
            await refreshBackups()
            statusText = text("Backup renamed", "备份已重命名")
            isBusy = false
            return true
        } catch {
            noticeError(error)
            isBusy = false
            return false
        }
    }

    func revealBackup(_ backup: BackupRecord) async {
        guard let client else { return }
        do {
            let _: MutationResponse = try await client.post("api/reveal-backup", body: BackupNameBody(name: backup.name))
        } catch { noticeError(error) }
    }

    func applyLayout() async {
        guard let client, let layout else { return }
        guard !hasLayoutRuleViolations else {
            requestApply()
            return
        }
        isBusy = true
        do {
            let validation: MutationResponse = try await client.post("api/validate", body: LayoutBody(layout: layout))
            if let warnings = validation.warnings, !warnings.isEmpty {
                statusText = warnings.joined(separator: " · ")
            }
            let response: MutationResponse = try await client.post("api/apply", body: ApplyBody(
                layout: layout, createBackup: createBackupBeforeApply, confirmToken: "APPLY_NATIVE_LAYOUT"
            ))
            if let fresh = response.layout { self.layout = fresh }
            else { self.layout = try await client.get("api/layout") }
            await refreshBackups()
            undoStack.removeAll(); redoStack.removeAll()
            baselineData = self.layout.flatMap { try? encoder.encode($0) }
            updateDirtyState()
            showApplySheet = false
            statusText = text("Layout written to the native database", "布局已写入原生数据库")
            if let warnings = response.warnings, !warnings.isEmpty {
                notice = Notice(
                    title: text("Completed with Warnings", "已完成，但有提示"),
                    message: warnings.joined(separator: "\n")
                )
            }
        } catch { noticeError(error) }
        isBusy = false
    }

    func restore(_ request: RestoreRequest, createSafetyBackup: Bool) async -> Bool {
        guard let client else { return false }
        isBusy = true
        do {
            let response: MutationResponse = try await client.post("api/restore", body: RestoreBody(
                name: request.backup.name, mode: request.mode.rawValue,
                createSafetyBackup: createSafetyBackup, confirmToken: "RESTORE_NATIVE_LAYOUT"
            ))
            if let fresh = response.layout { layout = fresh }
            else { layout = try await client.get("api/layout") }
            await refreshBackups()
            currentPage = 0; undoStack.removeAll(); redoStack.removeAll()
            baselineData = layout.flatMap { try? encoder.encode($0) }
            updateDirtyState()
            statusText = text("Backup restored", "备份已恢复")
            if let warnings = response.warnings, !warnings.isEmpty {
                notice = Notice(
                    title: text("Restored with Warnings", "恢复完成，但有提示"),
                    message: warnings.joined(separator: "\n")
                )
            }
            isBusy = false
            return true
        } catch {
            noticeError(error)
            isBusy = false
            return false
        }
    }

    func reveal(_ app: CatalogApp) async {
        guard let client, !app.path.isEmpty else { return }
        do {
            let _: MutationResponse = try await client.post("api/reveal", body: BundleIDBody(bundleID: app.bundleID))
        } catch { noticeError(error) }
    }

    func chooseLanguage(_ value: String) {
        language = value
        showLanguagePicker = false
        statusText = text("Ready", "准备就绪")
    }

    private func noticeError(_ error: Error) {
        notice = Notice(title: text("Operation Failed", "操作失败"), message: error.localizedDescription)
    }
}

private func backupNewestFirst(_ lhs: BackupRecord, _ rhs: BackupRecord) -> Bool {
    let left = parseBackupDate(lhs.createdAt)
    let right = parseBackupDate(rhs.createdAt)
    if left != right { return left > right }
    return lhs.name > rhs.name
}

private func parseBackupDate(_ value: String) -> Date {
    if let date = ISO8601DateFormatter().date(from: value) { return date }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return formatter.date(from: value) ?? .distantPast
}
