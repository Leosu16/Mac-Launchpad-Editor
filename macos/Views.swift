import AppKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: EditorStore
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HSplitView {
                    NavigationSplitView(columnVisibility: $columns) {
                        PageSidebar()
                            .navigationSplitViewColumnWidth(min: 145, ideal: 165, max: 195)
                    } detail: {
                        LayoutCanvas()
                    }
                    .frame(minWidth: 805, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)

                    CatalogSidebar()
                        .frame(minWidth: 300, idealWidth: 300, maxWidth: 520, maxHeight: .infinity)
                }
                .navigationTitle(store.text("Mac Native Launchpad Layout Editor", "Mac 原生 Launchpad 布局编辑器"))
                .toolbar { toolbar }

                if store.isLoading { loadingOverlay }
                if store.showLanguagePicker { LanguagePickerOverlay() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            StatusBar()
        }
        .task { if store.layout == nil { await store.load() } }
        .sheet(isPresented: $store.showBackupsSheet) { BackupSheet() }
        .sheet(isPresented: $store.showApplySheet) { ApplySheet() }
        .alert(item: $store.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .default(Text(store.text("OK", "确定"))))
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { store.undo() } label: {
                Label(store.text("Undo", "撤销"), systemImage: "arrow.uturn.backward")
            }
            .disabled(!store.canUndo)
            Button { store.redo() } label: {
                Label(store.text("Redo", "重做"), systemImage: "arrow.uturn.forward")
            }
            .disabled(!store.canRedo)
            Button { Task { await store.createBackup() } } label: {
                Label(store.text("Back Up", "立即备份"), systemImage: "externaldrive.badge.plus")
            }
            .disabled(store.isBusy)
            Button { store.showBackupsSheet = true; Task { await store.refreshBackups() } } label: {
                Label(store.text("Backups", "备份与恢复"), systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
            }
            Button { store.requestApply() } label: {
                Label(store.text("Apply", "应用到原生数据库"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.layout == nil || store.isBusy)
        }
    }

    private var loadingOverlay: some View {
        ZStack {
            Color.black.opacity(0.12).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text(store.text("Reading the native Launchpad database…", "正在读取原生 Launchpad 数据库…"))
                    .font(.headline)
            }
            .padding(28)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
        }
    }
}

struct PageSidebar: View {
    @EnvironmentObject private var store: EditorStore

    var body: some View {
        List(selection: Binding(get: { store.currentPage }, set: { store.selectPage($0) })) {
            Section {
                ForEach(Array((store.layout?.pages ?? []).enumerated()), id: \.offset) { index, page in
                    PageRow(index: index, count: page.count)
                        .tag(index)
                }
                Button { store.addPage() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(store.text("New Page", "新建页面"))
                            .fontWeight(.medium)
                        Spacer()
                    }
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .help(store.text("Add page", "添加页面"))
            } header: {
                HStack {
                    Text(store.text("Pages", "页面"))
                    Spacer()
                    Text("\(store.layout?.pages.count ?? 0)")
                        .monospacedDigit()
                }
            } footer: {
                Label(store.text("Classic Launchpad grid · 7 × 5", "经典启动台网格 · 7 × 5"),
                      systemImage: "square.grid.3x3")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
    }
}

struct PageRow: View {
    @EnvironmentObject private var store: EditorStore
    let index: Int
    let count: Int
    @State private var receivesApp = false
    @State private var receivesPage = false
    private var overflow: Int { max(0, count - store.pageCapacity) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(index == store.currentPage ? Color.accentColor : Color.secondary.opacity(0.13))
                    Text("\(index + 1)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(index == store.currentPage ? .white : .primary)
                }
                .frame(width: 25, height: 25)
                Text(store.text("Page \(index + 1)", "第 \(index + 1) 页"))
                    .fontWeight(index == store.currentPage ? .semibold : .regular)
                    .lineLimit(1)
                Spacer()
                if overflow > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
            HStack(spacing: 7) {
                ProgressView(value: Double(min(count, store.pageCapacity)), total: Double(store.pageCapacity))
                    .progressViewStyle(.linear)
                    .tint(overflow > 0 ? .red : .accentColor)
                Text("\(count)/\(store.pageCapacity)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(overflow > 0 ? Color.red : Color.secondary)
            }
            if overflow > 0 {
                Text(store.text("Over by \(overflow) · fix before applying",
                                "超出 \(overflow) 个 · 写入前需调整"))
                    .font(.caption2.bold())
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 7)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .background {
            if receivesApp || receivesPage || overflow > 0 {
                RoundedRectangle(cornerRadius: 10)
                    .fill(overflow > 0 ? Color.red.opacity(0.1) : Color.accentColor.opacity(0.14))
                    .glassEffect(.regular, in: .rect(cornerRadius: 10))
            }
        }
        .overlay(alignment: receivesPage ? .top : .trailing) {
            if receivesPage {
                Capsule().fill(Color.accentColor).frame(height: 3).padding(.horizontal, 4)
            } else if receivesApp {
                Image(systemName: "arrow.right.circle.fill")
                    .foregroundStyle(.white, Color.accentColor)
                    .symbolRenderingMode(.palette)
                    .offset(x: 5)
            }
        }
        .scaleEffect(receivesApp || receivesPage ? 1.02 : 1)
        .animation(.snappy(duration: 0.18), value: receivesApp || receivesPage)
        .onTapGesture { store.selectPage(index) }
        .draggable(PageDragItem(index: index))
        .dropDestination(for: PageDragItem.self) { items, location in
            guard let drag = items.first else { return false }
            store.movePage(from: drag.index, toInsertionIndex: index + (location.y > 20 ? 1 : 0))
            return true
        } isTargeted: { targeted in
            receivesPage = targeted
            store.pageDropTarget = targeted ? index : nil
        }
        .dropDestination(for: LayoutDragItem.self) { items, _ in
            guard let drag = store.activeNodeDrag ?? items.first, drag.page >= 0 else { return false }
            withAnimation(.snappy) { store.moveNode(drag, toPage: index) }
            store.clearNodeDropPreview(endDrag: true)
            return true
        } isTargeted: { targeted in
            receivesApp = targeted
            if targeted { store.selectPage(index) }
        }
        .contextMenu {
            Button(role: .destructive) {
                store.selectPage(index)
                store.deleteCurrentPage()
            } label: {
                Label(store.text("Delete Page", "删除页面"), systemImage: "trash")
            }
        }
        .help(store.text("Drag to reorder this page, or drop an app here to move it.",
                         "拖动可调整整页顺序；把应用放到这里可移至本页。"))
    }
}

struct LayoutCanvas: View {
    @EnvironmentObject private var store: EditorStore

    var page: [LayoutNode] {
        guard let layout = store.layout, layout.pages.indices.contains(store.currentPage) else { return [] }
        return layout.pages[store.currentPage]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            NativeLaunchpadGrid(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .layoutPriority(1)
            Divider()
            pageIndicator
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.snappy(duration: 0.24), value: store.currentPage)
        .background {
            LinearGradient(colors: [.accentColor.opacity(0.055), .clear, .purple.opacity(0.035)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: 7) {
            ForEach(store.layout?.pages.indices ?? 0..<0, id: \.self) { index in
                Button { store.selectPage(index) } label: {
                    Circle()
                        .fill(index == store.currentPage ? Color.primary : Color.secondary.opacity(0.34))
                        .frame(width: index == store.currentPage ? 8 : 6,
                               height: index == store.currentPage ? 8 : 6)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                .help(store.text("Page \(index + 1)", "第 \(index + 1) 页"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: .capsule)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.text("Page \(store.currentPage + 1)", "第 \(store.currentPage + 1) 页"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                let folders = page.filter { if case .folder = $0 { true } else { false } }.count
                let missing = page.reduce(0) { $0 + store.missingCount(in: $1) }
                Text(store.text("\(page.count) positions · \(folders) folders · \(missing) missing · capacity 35",
                                "\(page.count) 个位置 · \(folders) 个文件夹 · \(missing) 个应用未找到 · 容量 35"))
                    .foregroundStyle(page.count > store.pageCapacity ? Color.red : Color.secondary)
            }
            Spacer()
            let overflow = max(0, page.count - store.pageCapacity)
            if overflow > 0 {
                Label(store.text("Over capacity by \(overflow)", "超出容量 \(overflow) 个"),
                      systemImage: "exclamationmark.triangle.fill")
                    .fontWeight(.semibold)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                    .help(store.text("Move or remove the red items before applying the layout.",
                                     "写入布局前，请移走或删除红色项目。"))
            }
            let missing = page.reduce(0) { $0 + store.missingCount(in: $1) }
            if missing > 0 {
                Button(role: .destructive) { store.cleanMissingOnCurrentPage() } label: {
                    Label(store.text("Remove \(missing) Missing", "清理本页 \(missing) 个失效应用"), systemImage: "exclamationmark.triangle")
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }
}

struct AppIcon: View {
    @EnvironmentObject private var store: EditorStore
    let bundleID: String
    let title: String
    let size: CGFloat

    var body: some View {
        CachedAppIconImage(bundleID: bundleID, url: store.iconURL(for: bundleID))
        .frame(width: size, height: size)
        .clipped()
    }
}

struct CatalogSidebar: View {
    @EnvironmentObject private var store: EditorStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(store.text("Installed Apps", "已安装应用")).font(.title3.bold())
                Spacer()
                Menu {
                    Toggle(isOn: $store.showComponents) {
                        Text(store.text("Show Helpers & Other Locations", "显示辅助组件与其他位置"))
                    }
                    Text(store.text("Normal applications are shown by default.", "默认仅显示常规应用。"))
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                .menuStyle(.borderlessButton)
                .help(store.text("App list options", "应用列表选项"))
                Button { Task { await store.refreshCatalog() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(store.isBusy)
                    .help(store.text("Rescan apps", "重新扫描应用"))
            }
            .padding([.horizontal, .top], 16)

            HStack(spacing: 10) {
                Label(store.text("Interface Language", "界面语言"), systemImage: "globe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("English") { store.chooseLanguage("en") }
                    Button("中文") { store.chooseLanguage("zh") }
                } label: {
                    Text(store.isChinese ? "中文" : "English")
                        .font(.caption.bold())
                        .frame(minWidth: 52)
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .help(store.text("Change interface language", "切换界面语言"))
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            TextField(store.text("Search name or Bundle ID", "搜索名称或 Bundle ID"), text: $store.searchText)
                .textFieldStyle(.roundedBorder)
                .padding(12)

            GlassFilterPicker(selection: $store.catalogFilter)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider()
            List(store.catalogEntries) { entry in CatalogRow(entry: entry) }
                .listStyle(.plain)
                .overlay {
                    if store.catalogEntries.isEmpty {
                        ContentUnavailableView(store.text("No Apps", "没有符合条件的应用"),
                                               systemImage: "magnifyingglass",
                                               description: Text(store.text("Try another filter or search.", "请更换筛选条件或搜索内容。")))
                    }
                }
        }
    }
}

private struct GlassFilterPicker: View {
    @EnvironmentObject private var store: EditorStore
    @Binding var selection: CatalogFilter
    @State private var hovered: CatalogFilter?
    @Namespace private var slider

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 3) {
                ForEach(CatalogFilter.allCases) { filter in
                    Button {
                        withAnimation(.snappy(duration: 0.24, extraBounce: 0.08)) { selection = filter }
                    } label: {
                        Text(title(for: filter))
                            .font(.system(size: 12, weight: selection == filter ? .semibold : .medium))
                            .foregroundStyle(selection == filter ? .primary : .secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .contentShape(Capsule())
                            .background {
                                if selection == filter {
                                    Capsule()
                                        .fill(Color.accentColor.opacity(0.16))
                                        .glassEffect(.regular, in: .capsule)
                                        .matchedGeometryEffect(id: "catalog-filter-slider", in: slider)
                                } else if hovered == filter {
                                    Capsule().fill(.primary.opacity(0.065))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .onHover { isInside in
                        withAnimation(.easeOut(duration: 0.14)) { hovered = isInside ? filter : nil }
                    }
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary.opacity(0.28), in: Capsule())
            .glassEffect(.regular, in: .capsule)
            .contentShape(Capsule())
            .simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .local)
                    .onChanged { value in
                        updateSelection(at: value.location.x, width: geometry.size.width)
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(store.text("App filter", "应用筛选"))
        }
        .frame(height: 39)
    }

    private func updateSelection(at x: CGFloat, width: CGFloat) {
        let filters = CatalogFilter.allCases
        let normalized = min(max(x, 0), max(0, width - 0.001)) / max(1, width)
        let index = min(filters.count - 1, max(0, Int(normalized * CGFloat(filters.count))))
        let next = filters[index]
        guard next != selection else { return }
        withAnimation(.snappy(duration: 0.18, extraBounce: 0.05)) {
            selection = next
        }
    }

    private func title(for filter: CatalogFilter) -> String {
        switch filter {
        case .notAdded: return store.text("Not Added", "未添加")
        case .added: return store.text("Added", "已添加")
        case .missing: return store.text("Missing", "已失效")
        case .all: return store.text("All", "全部")
        }
    }
}

struct CatalogRow: View {
    @EnvironmentObject private var store: EditorStore
    let entry: CatalogEntry

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            AppIcon(bundleID: entry.app.bundleID, title: entry.app.title, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.app.title).fontWeight(.semibold).lineLimit(2)
                Text(entry.app.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(stateText).font(.caption2).foregroundStyle(stateColor).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actionButton
        }
        .padding(.vertical, 5)
        .contextMenu {
            if !entry.app.path.isEmpty {
                Button { Task { await store.reveal(entry.app) } } label: {
                    Label(store.text("Show in Finder", "在 Finder 中显示"), systemImage: "folder")
                }
                Text(entry.app.path)
            }
            switch entry.state {
            case .notAdded: Button(store.text("Add to Current Page", "添加到当前页面")) { store.addCatalogApp(entry.app) }
            case .added, .missing: Button(role: .destructive) { store.removeBundleID(entry.app.bundleID) } label: { Text(store.text("Remove from Layout", "从布局移除")) }
            }
        }
    }

    @ViewBuilder private var actionButton: some View {
        switch entry.state {
        case .notAdded:
            Button { store.addCatalogApp(entry.app) } label: { Image(systemName: "plus") }
                .buttonStyle(.glass)
                .help(store.text("Add to layout", "添加到布局"))
        case .added:
            Menu {
                Button { Task { await store.reveal(entry.app) } } label: { Label(store.text("Show in Finder", "在 Finder 中显示"), systemImage: "folder") }
                Button(role: .destructive) { store.removeBundleID(entry.app.bundleID) } label: { Label(store.text("Remove", "移除"), systemImage: "minus.circle") }
            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton)
        case .missing:
            Button(role: .destructive) { store.removeBundleID(entry.app.bundleID) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        }
    }

    private var stateText: String {
        switch entry.state {
        case .notAdded: return store.text("Not added · \(localizedSource)", "未添加 · \(localizedSource)")
        case .added(let page, let folder):
            return store.text("Added · Page \(page + 1)\(folder.map { " / \($0)" } ?? "")",
                              "已添加 · 第 \(page + 1) 页\(folder.map { " / \($0)" } ?? "")")
        case .missing(let page, let folder):
            return store.text("Missing · Page \(page + 1)\(folder.map { " / \($0)" } ?? "")",
                              "已失效 · 第 \(page + 1) 页\(folder.map { " / \($0)" } ?? "")")
        }
    }

    private var stateColor: Color {
        switch entry.state { case .notAdded: return .green; case .added: return .blue; case .missing: return .orange }
    }

    private var localizedSource: String {
        switch entry.app.sourceKey {
        case "applications": return "Applications"
        case "systemApps": return store.text("System Applications", "系统应用")
        case "userApps": return store.text("User Applications", "用户应用")
        default: return store.text("Other Location", "其他位置")
        }
    }
}

struct StatusBar: View {
    @EnvironmentObject private var store: EditorStore
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(store.isBusy ? Color.orange : Color.green).frame(width: 7, height: 7)
            Text(store.isBusy ? store.text("Working…", "正在处理…") : store.statusText).lineLimit(1)
            Spacer()
            if store.isDirty {
                Label(store.text("Unsaved layout changes", "布局尚未写入"), systemImage: "circle.fill")
                    .symbolRenderingMode(.palette).foregroundStyle(.orange, .orange).font(.caption)
            }
            if store.hasLayoutRuleViolations {
                Label(store.text("Fix red pages before applying", "请先调整红色页面"),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption.bold())
            }
            if !store.databasePath.isEmpty {
                Text(store.databasePath).lineLimit(1).truncationMode(.middle).help(store.databasePath)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

struct LanguagePickerOverlay: View {
    @EnvironmentObject private var store: EditorStore

    var body: some View {
        ZStack {
            Color.black.opacity(0.22).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "square.grid.3x3.square.fill")
                    .font(.system(size: 48))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .blue)
                VStack(spacing: 7) {
                    Text("Choose a Language · 选择语言").font(.title2.bold())
                    Text("You can change this later above the app list.\n之后可随时在应用列表上方切换。")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                HStack(spacing: 12) {
                    Button("English") { store.chooseLanguage("en") }
                        .buttonStyle(.glassProminent).controlSize(.large)
                    Button("中文") { store.chooseLanguage("zh") }
                        .buttonStyle(.glass).controlSize(.large)
                }
            }
            .padding(34)
            .frame(width: 420)
            .glassEffect(.regular, in: .rect(cornerRadius: 30))
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

struct ApplySheet: View {
    @EnvironmentObject private var store: EditorStore
    @Environment(\.dismiss) private var dismiss

    private var counts: (pages: Int, apps: Int, folders: Int) {
        guard let layout = store.layout else { return (0, 0, 0) }
        var apps = 0, folders = 0
        for node in layout.pages.flatMap({ $0 }) {
            apps += node.apps.count
            if case .folder = node { folders += 1 }
        }
        return (layout.pages.count, apps, folders)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Image(systemName: "externaldrive.fill.badge.checkmark").font(.system(size: 34)).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.text("Apply Layout", "应用布局")).font(.title2.bold())
                    Text(store.text("Write these changes to the native legacy database.", "将这些更改写入原生遗留数据库。"))
                        .foregroundStyle(.secondary)
                }
            }
            GroupBox {
                LabeledContent(store.text("Pages", "页面"), value: "\(counts.pages)")
                LabeledContent(store.text("Apps", "应用"), value: "\(counts.apps)")
                LabeledContent(store.text("Folders", "文件夹"), value: "\(counts.folders)")
            }
            if store.hasLayoutRuleViolations {
                VStack(alignment: .leading, spacing: 6) {
                    Label(store.text("The layout cannot be applied yet", "当前布局暂时不能写入"),
                          systemImage: "exclamationmark.triangle.fill")
                        .fontWeight(.semibold)
                    ForEach(store.overCapacityPages, id: \.page) { issue in
                        Text(store.text("Page \(issue.page + 1): \(issue.count)/\(store.pageCapacity)",
                                        "第 \(issue.page + 1) 页：\(issue.count)/\(store.pageCapacity)"))
                    }
                }
                .foregroundStyle(.red)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            Toggle(isOn: $store.createBackupBeforeApply) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.text("Create a backup before writing", "写入前创建备份")).fontWeight(.semibold)
                    Text(store.text("Recommended. Disable it only when you are intentionally avoiding extra backups.",
                                    "推荐保持开启；只有明确不想增加备份时才关闭。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(store.text("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(store.createBackupBeforeApply ? store.text("Back Up & Apply", "备份并写入") : store.text("Apply", "直接写入")) {
                    Task { await store.applyLayout() }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(store.isBusy || store.hasLayoutRuleViolations)
            }
        }
        .padding(26)
        .frame(width: 520)
    }
}

struct BackupSheet: View {
    @EnvironmentObject private var store: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var deleteTarget: BackupRecord?
    @State private var renameTarget: RenameBackupRequest?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.text("Backups & Restore", "备份与恢复")).font(.title2.bold())
                    Text(store.text("Newest backups appear first. Restore options are confirmed before writing.",
                                    "按时间从新到旧排列；恢复前可以确认相关选项。"))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await store.createBackup() } } label: { Label(store.text("New Backup", "立即备份"), systemImage: "plus") }
                    .buttonStyle(.glassProminent)
                Button { dismiss() } label: { Image(systemName: "xmark") }.keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider()
            if store.backups.isEmpty {
                ContentUnavailableView(store.text("No Backups", "暂无备份"), systemImage: "externaldrive",
                                       description: Text(store.text("Create a backup before editing the database.", "建议先创建备份再修改数据库。")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.backups) { backup in
                    BackupRow(backup: backup, deleteTarget: $deleteTarget, renameTarget: $renameTarget)
                }
                    .listStyle(.inset)
            }
        }
        .frame(minWidth: 880, minHeight: 560)
        .alert(item: $deleteTarget) { backup in
            Alert(title: Text(store.text("Delete Backup?", "删除这个备份？")),
                  message: Text(backup.name),
                  primaryButton: .destructive(Text(store.text("Delete", "删除"))) { Task { await store.deleteBackup(backup) } },
                  secondaryButton: .cancel())
        }
        .sheet(item: $store.restoreRequest) { request in RestoreOptionsSheet(request: request) }
        .sheet(item: $renameTarget) { request in RenameBackupSheet(request: request) }
    }
}

struct BackupRow: View {
    @EnvironmentObject private var store: EditorStore
    let backup: BackupRecord
    @Binding var deleteTarget: BackupRecord?
    @Binding var renameTarget: RenameBackupRequest?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "externaldrive.fill").font(.title2).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 4) {
                Text(localizedReason).fontWeight(.semibold)
                Text("\(displayDate) · \(ByteCountFormatter.string(fromByteCount: backup.size, countStyle: .file))")
                    .foregroundStyle(.secondary)
                Text(backup.name).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(store.text("Content Restore", "内容写入")) {
                store.restoreRequest = RestoreRequest(backup: backup, mode: .write)
            }
            .buttonStyle(.glassProminent)
            Button(store.text("File Replace", "原文件替换")) {
                store.restoreRequest = RestoreRequest(backup: backup, mode: .replace)
            }
            .buttonStyle(.glass)
            Menu {
                Button { renameTarget = RenameBackupRequest(backup: backup) } label: {
                    Label(store.text("Rename", "重命名"), systemImage: "pencil")
                }
                Button { Task { await store.revealBackup(backup) } } label: {
                    Label(store.text("Show in Finder", "在 Finder 中显示"), systemImage: "folder")
                }
                Divider()
                Button(role: .destructive) { deleteTarget = backup } label: {
                    Label(store.text("Delete", "删除"), systemImage: "trash")
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton)
            .help(store.text("More backup actions", "更多备份操作"))
        }
        .padding(.vertical, 7)
    }

    private var displayDate: String { backup.createdAt.replacingOccurrences(of: "T", with: " ") }
    private var localizedReason: String {
        if store.isChinese {
            if backup.reason == "Manual backup" { return "手动备份" }
            if backup.reason == "Before applying layout" { return "应用布局前" }
            if backup.reason.hasPrefix("Safety before restore") || backup.reason == "Before restoring backup" { return "恢复前安全备份" }
        } else {
            if backup.reason == "手动备份" { return "Manual backup" }
            if backup.reason == "应用布局前" { return "Before applying layout" }
        }
        return backup.reason
    }
}

struct RestoreOptionsSheet: View {
    @EnvironmentObject private var store: EditorStore
    @Environment(\.dismiss) private var dismiss
    let request: RestoreRequest
    @State private var createSafetyBackup = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(systemName: request.mode == .replace ? "doc.badge.arrow.up.fill" : "arrow.down.doc.fill")
                    .font(.system(size: 36)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.text("Restore Backup", "恢复备份")).font(.title2.bold())
                    Text(request.backup.reason).foregroundStyle(.secondary).lineLimit(2)
                }
            }

            GroupBox {
                LabeledContent(store.text("Restore mode", "恢复模式"), value: request.mode == .replace
                    ? store.text("Replace database file", "原文件替换")
                    : store.text("Write database contents", "内容写入"))
                LabeledContent(store.text("Backup time", "备份时间"),
                               value: request.backup.createdAt.replacingOccurrences(of: "T", with: " "))
            }

            Text(request.mode == .replace
                ? store.text("The selected SQLite file will replace the current native database file.",
                             "所选 SQLite 文件将替换当前原生数据库文件。")
                : store.text("The selected SQLite contents will be written into the current database file.",
                             "所选 SQLite 内容将写入当前数据库文件。"))
                .foregroundStyle(.secondary)

            Toggle(isOn: $createSafetyBackup) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.text("Back up the current layout before restoring", "恢复前备份当前布局"))
                        .fontWeight(.semibold)
                    Text(store.text("Recommended. This keeps the current database available if you want to undo the restore later.",
                                    "推荐保持开启，之后仍可恢复到当前数据库布局。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack {
                Button(store.text("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if store.isBusy { ProgressView().controlSize(.small) }
                Button(store.text("Restore", "恢复")) {
                    Task {
                        if await store.restore(request, createSafetyBackup: createSafetyBackup) { dismiss() }
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(.orange)
                .keyboardShortcut(.defaultAction)
                .disabled(store.isBusy)
            }
        }
        .padding(26)
        .frame(width: 540)
    }
}

struct RenameBackupSheet: View {
    @EnvironmentObject private var store: EditorStore
    @Environment(\.dismiss) private var dismiss
    let request: RenameBackupRequest
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "pencil.and.outline").font(.system(size: 32)).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.text("Rename Backup", "重命名备份")).font(.title2.bold())
                    Text(request.backup.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            TextField(store.text("Backup name", "备份名称"), text: $newName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { rename() }
            Text(store.text("The SQLite file and its metadata file will be renamed together.",
                            "SQLite 文件和配套的元数据文件会一起重命名。"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(store.text("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if store.isBusy { ProgressView().controlSize(.small) }
                Button(store.text("Rename", "重命名")) { rename() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isBusy)
            }
        }
        .padding(26)
        .frame(width: 500)
        .onAppear { newName = URL(fileURLWithPath: request.backup.name).deletingPathExtension().lastPathComponent }
    }

    private func rename() {
        Task {
            if await store.renameBackup(request.backup, to: newName) { dismiss() }
        }
    }
}
