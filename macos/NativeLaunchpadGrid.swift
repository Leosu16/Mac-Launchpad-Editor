import AppKit
import SwiftUI

final class NativeIconCache {
    static let shared = NativeIconCache()

    private let cache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var waiters: [String: [(NSImage?) -> Void]] = [:]

    private init() {
        cache.countLimit = 512
        cache.totalCostLimit = 128 * 1024 * 1024
    }

    func image(for key: String, url: URL?, completion: @escaping (NSImage?) -> Void) {
        if let cached = cache.object(forKey: key as NSString) {
            completion(cached)
            return
        }
        guard let url else {
            completion(nil)
            return
        }

        lock.lock()
        if waiters[key] != nil {
            waiters[key]?.append(completion)
            lock.unlock()
            return
        }
        waiters[key] = [completion]
        lock.unlock()

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let image = data.flatMap(NSImage.init(data:))
            if let image {
                self?.cache.setObject(image, forKey: key as NSString, cost: data?.count ?? 0)
            }
            self?.lock.lock()
            let callbacks = self?.waiters.removeValue(forKey: key) ?? []
            self?.lock.unlock()
            DispatchQueue.main.async {
                callbacks.forEach { $0(image) }
            }
        }.resume()
    }
}

final class CachedIconImageView: NSImageView {
    var representedKey = ""
    override var intrinsicContentSize: NSSize { .zero }
}

struct CachedAppIconImage: NSViewRepresentable {
    let bundleID: String
    let url: URL?

    func makeNSView(context: Context) -> CachedIconImageView {
        let view = CachedIconImageView(frame: .zero)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: CachedIconImageView, context: Context) {
        guard view.representedKey != bundleID else { return }
        view.representedKey = bundleID
        view.image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
        NativeIconCache.shared.image(for: bundleID, url: url) { [weak view] image in
            guard view?.representedKey == bundleID else { return }
            view?.image = image ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
        }
    }
}

private final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}

private final class NativeLaunchpadCellView: NSView {
    private let iconView = NSImageView()
    private let folderPlate = FlippedContainerView()
    private var miniIcons: [NSImageView] = []
    private let titleField = NSTextField(labelWithString: "")
    private let missingBadge = NSTextField(labelWithString: "!")
    private var representedToken = ""
    private var isOverflow = false
    var representedIndex = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.unregisterDraggedTypes()
        addSubview(iconView)

        folderPlate.wantsLayer = true
        folderPlate.layer?.cornerRadius = 17
        folderPlate.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.09).cgColor
        folderPlate.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        folderPlate.layer?.borderWidth = 0.5
        addSubview(folderPlate)

        for _ in 0..<9 {
            let image = NSImageView()
            image.imageScaling = .scaleProportionallyUpOrDown
            folderPlate.addSubview(image)
            miniIcons.append(image)
        }

        titleField.alignment = .center
        titleField.font = .systemFont(ofSize: 13, weight: .regular)
        titleField.maximumNumberOfLines = 2
        titleField.lineBreakMode = .byTruncatingTail
        titleField.cell?.wraps = true
        titleField.textColor = .labelColor
        addSubview(titleField)

        missingBadge.alignment = .center
        missingBadge.font = .systemFont(ofSize: 10, weight: .bold)
        missingBadge.textColor = .white
        missingBadge.wantsLayer = true
        missingBadge.layer?.backgroundColor = NSColor.systemOrange.cgColor
        missingBadge.layer?.cornerRadius = 8
        missingBadge.isHidden = true
        addSubview(missingBadge)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let labelHeight: CGFloat = 36
        let availableIconHeight = max(34, bounds.height - labelHeight - 6)
        let side = min(76, bounds.width * 0.55, availableIconHeight)
        let iconX = (bounds.width - side) / 2
        iconView.frame = CGRect(x: iconX, y: 2, width: side, height: side)
        folderPlate.frame = iconView.frame
        titleField.frame = CGRect(x: 3, y: side + 7, width: bounds.width - 6, height: labelHeight)
        missingBadge.frame = CGRect(x: iconView.frame.maxX - 15, y: iconView.frame.minY - 2, width: 17, height: 17)

        let inset = side * 0.12
        let spacing = max(2, side * 0.035)
        let miniSide = (side - inset * 2 - spacing * 2) / 3
        for (index, image) in miniIcons.enumerated() {
            let row = index / 3
            let column = index % 3
            image.frame = CGRect(x: inset + CGFloat(column) * (miniSide + spacing),
                                 y: inset + CGFloat(row) * (miniSide + spacing),
                                 width: miniSide,
                                 height: miniSide)
        }
    }

    func configure(node: LayoutNode,
                   index: Int,
                   overflow: Bool,
                   missing: Bool,
                   iconURL: @escaping (String) -> URL?) {
        representedIndex = index
        representedToken = node.id
        isOverflow = overflow
        titleField.stringValue = node.title
        setAccessibilityLabel(node.title)
        missingBadge.isHidden = !missing
        layer?.borderWidth = overflow ? 2 : 0
        layer?.borderColor = overflow ? NSColor.systemRed.cgColor : NSColor.clear.cgColor
        layer?.backgroundColor = overflow ? NSColor.systemRed.withAlphaComponent(0.08).cgColor : NSColor.clear.cgColor
        titleField.textColor = overflow ? .systemRed : .labelColor

        switch node {
        case .app(let app):
            folderPlate.isHidden = true
            iconView.isHidden = false
            iconView.image = placeholderImage()
            miniIcons.forEach { $0.image = nil }
            load(app: app, into: iconView, token: representedToken, iconURL: iconURL)
        case .folder(let folder):
            folderPlate.isHidden = false
            iconView.isHidden = true
            iconView.image = nil
            for (slot, view) in miniIcons.enumerated() {
                view.image = nil
                guard folder.apps.indices.contains(slot) else { continue }
                let app = folder.apps[slot]
                load(app: app, into: view, token: representedToken, iconURL: iconURL)
            }
        }
        needsLayout = true
    }

    func configure(app: AppNode,
                   index: Int,
                   missing: Bool,
                   iconURL: @escaping (String) -> URL?) {
        configure(node: .app(app), index: index, overflow: false, missing: missing, iconURL: iconURL)
    }

    func setDropHighlighted(_ highlighted: Bool, combine: Bool = false) {
        layer?.borderWidth = highlighted ? 3 : 0
        layer?.borderColor = highlighted ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        layer?.backgroundColor = highlighted
            ? NSColor.controlAccentColor.withAlphaComponent(combine ? 0.15 : 0.08).cgColor
            : (isOverflow ? NSColor.systemRed.withAlphaComponent(0.08).cgColor : NSColor.clear.cgColor)
        if !highlighted {
            layer?.borderWidth = isOverflow ? 2 : 0
            layer?.borderColor = isOverflow ? NSColor.systemRed.cgColor : NSColor.clear.cgColor
        }
    }

    private func load(app: AppNode,
                      into imageView: NSImageView,
                      token: String,
                      iconURL: @escaping (String) -> URL?) {
        let key = app.bundleID
        NativeIconCache.shared.image(for: key, url: iconURL(key)) { [weak self, weak imageView] image in
            guard let self, self.representedToken == token else { return }
            imageView?.image = image ?? self.placeholderImage()
        }
    }

    private func placeholderImage() -> NSImage? {
        NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
    }
}

final class CommitTextField: NSTextField, NSTextFieldDelegate {
    var onCommit: ((String) -> Void)?
    var onEditingFinished: (() -> Void)?

    private var originalValue = ""
    private var editingName = false
    private var resolvingEdit = false
    private var hovered = false
    private var suppressesNextMouseUp = false
    private var hoverTrackingArea: NSTrackingArea?

    var isEditingName: Bool { editingName }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        delegate = self
        isEditable = true
        isSelectable = true
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = .systemFont(ofSize: 22, weight: .bold)
        alignment = .center
        lineBreakMode = .byTruncatingTail
        wantsLayer = true
        layer?.cornerRadius = 9
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let tracking = NSTrackingArea(
            rect: bounds,
            options: [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
        hoverTrackingArea = tracking
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        guard !editingName else {
            super.mouseDown(with: event)
            return
        }
        suppressesNextMouseUp = true
        beginEditing()
    }

    override func mouseUp(with event: NSEvent) {
        if suppressesNextMouseUp {
            suppressesNextMouseUp = false
            return
        }
        super.mouseUp(with: event)
    }

    func updateDisplayedValue(_ value: String) {
        guard !editingName, currentEditor() == nil else { return }
        stringValue = value
        originalValue = value
    }

    func updateLanguage(isChinese: Bool) {
        let hint = isChinese ? "单击重命名文件夹" : "Click to rename this folder"
        toolTip = hint
        setAccessibilityHelp(hint)
    }

    func finishEditing(commit shouldCommit: Bool, restoreFocus: Bool = true) {
        guard editingName, !resolvingEdit else { return }
        resolvingEdit = true

        let candidate = (currentEditor()?.string ?? stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let accepted = shouldCommit && !candidate.isEmpty
        let finalValue = accepted ? candidate : originalValue
        currentEditor()?.string = finalValue
        stringValue = finalValue
        editingName = false

        if accepted, finalValue != originalValue { onCommit?(finalValue) }
        if restoreFocus { onEditingFinished?() }

        resolvingEdit = false
        updateAppearance()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard editingName, !resolvingEdit else { return }
        finishEditing(commit: true, restoreFocus: false)
    }

    func control(_ control: NSControl,
                 textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            finishEditing(commit: true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finishEditing(commit: false)
            return true
        default:
            return false
        }
    }

    private func beginEditing() {
        originalValue = stringValue
        selectText(nil)
        editingName = true
        if let editor = currentEditor() as? NSTextView {
            editor.selectedRange = NSRange(location: 0, length: editor.string.utf16.count)
        }
        updateAppearance()
    }

    private func updateAppearance() {
        let emphasized = hovered || editingName
        layer?.backgroundColor = emphasized
            ? NSColor.controlAccentColor.withAlphaComponent(editingName ? 0.13 : 0.07).cgColor
            : NSColor.clear.cgColor
        layer?.borderWidth = editingName ? 1 : 0
        layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
    }
}

final class NativeLaunchpadGridView: NSView {
    private enum DragOrigin {
        case main(LayoutDragItem, LayoutNode)
        case folder(FolderSelection, Int, AppNode)
    }

    private enum MainDropTarget: Equatable {
        case insertion(Int)
        case combine(Int)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var pageIndex = 0
    private var nodes: [LayoutNode] = []
    private var installedIDs: Set<String> = []
    private var isChinese = false
    private var displayedSelection: FolderSelection?
    private var displayedFolder: FolderNode?
    private var folderPage = 0
    private let folderItemsPerPage = 20
    private var mainCells: [NativeLaunchpadCellView] = []
    private var folderCells: [NativeLaunchpadCellView] = []
    private var dragPreview: NativeLaunchpadCellView?
    private var dragOrigin: DragOrigin?
    private var pressedIndex: Int?
    private var pressedPoint = CGPoint.zero
    private var mainDropTarget: MainDropTarget?
    private var folderDropIndex: Int?
    private var folderHoverTimer: Timer?
    private var edgeFlipTimer: Timer?
    private var edgeFlipDirection = 0
    private var wheelAccumulator: CGFloat = 0
    private var wheelDirection = 0
    private var lastWheelFlip = Date.distantPast
    private var pointer = CGPoint.zero
    private var contextIndex: Int?

    private var activeCells: [NativeLaunchpadCellView] {
        displayedSelection == nil ? mainCells : folderCells
    }

    private let backdrop = NSView()
    private let folderPanel = NSVisualEffectView()
    private let folderName = CommitTextField()
    private let folderPageLabel = NSTextField(labelWithString: "")

    var iconURL: ((String) -> URL?) = { _ in nil }
    var onSwitchPage: ((Int) -> Void)?
    var onOpenFolder: ((Int, Int) -> Void)?
    var onCloseFolder: (() -> Void)?
    var onMoveNode: ((LayoutDragItem, Int, Int?) -> Void)?
    var onCombineNode: ((LayoutDragItem, Int, Int) -> Void)?
    var onMoveIntoFolder: ((LayoutDragItem, FolderSelection, Int) -> Bool)?
    var onReorderFolder: ((FolderSelection, Int, Int) -> Void)?
    var onExtractFolderApp: ((FolderSelection, Int) -> LayoutDragItem?)?
    var onRenameFolder: ((FolderSelection, String) -> Void)?
    var onRemoveNode: ((Int, Int) -> Void)?
    var onMoveFolderAppOut: ((FolderSelection, String) -> Void)?
    var onRemoveBundleID: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        window?.acceptsMouseMovedEvents = true

        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.17).cgColor
        backdrop.alphaValue = 0
        backdrop.isHidden = true
        addSubview(backdrop)

        folderPanel.material = .popover
        folderPanel.blendingMode = .withinWindow
        folderPanel.state = .active
        folderPanel.wantsLayer = true
        folderPanel.layer?.cornerRadius = 28
        folderPanel.layer?.masksToBounds = true
        folderPanel.alphaValue = 0
        folderPanel.isHidden = true
        addSubview(folderPanel)

        folderName.isHidden = true
        addSubview(folderName)
        folderPageLabel.alignment = .center
        folderPageLabel.font = .systemFont(ofSize: 11, weight: .medium)
        folderPageLabel.textColor = .secondaryLabelColor
        folderPageLabel.isHidden = true
        addSubview(folderPageLabel)

        folderName.onCommit = { [weak self] name in
            guard let self, let selection = self.displayedSelection, !name.isEmpty else { return }
            self.onRenameFolder?(selection, name)
        }
        folderName.onEditingFinished = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let flippedPoint = NSPoint(x: point.x, y: bounds.height - point.y)
        if !folderName.isHidden, folderName.frame.contains(flippedPoint) { return folderName }
        return self
    }

    func update(page: Int,
                nodes: [LayoutNode],
                selection: FolderSelection?,
                installedIDs: Set<String>,
                isChinese: Bool,
                iconURL: @escaping (String) -> URL?) {
        let pageChanged = page != pageIndex
        let contentChanged = nodes != self.nodes || installedIDs != self.installedIDs || isChinese != self.isChinese
        self.pageIndex = page
        self.nodes = nodes
        self.installedIDs = installedIDs
        self.isChinese = isChinese
        self.iconURL = iconURL
        folderName.updateLanguage(isChinese: isChinese)

        let previousFolder = displayedFolder
        let folder = selection.flatMap { selection -> FolderNode? in
            guard selection.page == page,
                  nodes.indices.contains(selection.index),
                  case .folder(let folder) = nodes[selection.index] else { return nil }
            return folder
        }
        let selectionChanged = selection != displayedSelection
        let folderChanged = folder != previousFolder
        displayedSelection = folder == nil ? nil : selection
        displayedFolder = folder

        if selectionChanged {
            folderPage = 0
            if folder != nil { revealFolder(animated: dragOrigin == nil) }
            else { concealFolder(animated: false) }
        } else if folder != nil {
            updateFolderControls()
        }

        if pageChanged || contentChanged || selectionChanged || folderChanged {
            reloadCells(animated: pageChanged && dragOrigin == nil)
        }
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let panel = folderPanelFrame
        folderPanel.frame = panel
        let titleWidth = min(460, max(180, panel.width - 48))
        folderName.frame = CGRect(x: panel.midX - titleWidth / 2, y: panel.minY + 16,
                                  width: titleWidth, height: 34)
        folderPageLabel.frame = CGRect(x: panel.minX + 20, y: panel.maxY - 30,
                                       width: panel.width - 40, height: 18)
        layoutCells(animated: false)
    }

    override func mouseDown(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)

        if displayedSelection != nil, !folderPanelFrame.contains(pointer) {
            closeFolder(animated: true)
            return
        }

        pressedPoint = pointer
        pressedIndex = cellIndex(at: pointer)
        if let pressedIndex, let cell = activeCells.first(where: { $0.representedIndex == pressedIndex }) {
            cell.layer?.setAffineTransform(CGAffineTransform(scaleX: 0.94, y: 0.94))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        if dragOrigin == nil, let pressedIndex {
            let distance = hypot(pointer.x - pressedPoint.x, pointer.y - pressedPoint.y)
            if distance > 7 { beginDrag(at: pressedIndex) }
        }
        guard dragOrigin != nil else { return }
        updateDragPreview(at: pointer)

        if let selection = displayedSelection,
           !folderPanelFrame.insetBy(dx: -12, dy: -12).contains(pointer) {
            switch dragOrigin {
            case .main:
                // A drag that only hovered into a folder has not committed yet. Leaving
                // the panel closes it and resumes the same main-page drag immediately.
                displayedSelection = nil
                displayedFolder = nil
                concealFolder(animated: true)
                onCloseFolder?()
                reloadCells(animated: false)
                updateDragPreview(at: pointer)
            case .folder(let sourceSelection, let sourceIndex, _):
                guard sourceSelection == selection,
                      let moved = onExtractFolderApp?(selection, sourceIndex) else { return }
                let app = appFromDragOrigin()
                if let app { applyLocalFolderExtraction(selection: selection, sourceIndex: sourceIndex, app: app) }
                displayedSelection = nil
                displayedFolder = nil
                concealFolder(animated: true)
                if let app { dragOrigin = .main(moved, .app(app)) }
                reloadCells(animated: false)
                updateDragPreview(at: pointer)
            case nil:
                break
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        defer { resetPressedCell() }

        if dragOrigin != nil {
            finishDrag()
            return
        }

        guard let pressedIndex, cellIndex(at: pointer) == pressedIndex else { return }
        if displayedSelection == nil,
           nodes.indices.contains(pressedIndex),
           case .folder(let folder) = nodes[pressedIndex] {
            let selection = FolderSelection(page: pageIndex, index: pressedIndex)
            displayedSelection = selection
            displayedFolder = folder
            folderPage = 0
            revealFolder(animated: true)
            reloadCells(animated: false)
            onOpenFolder?(pageIndex, pressedIndex)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
    }

    override func scrollWheel(with event: NSEvent) {
        let horizontal = event.scrollingDeltaX
        let vertical = event.scrollingDeltaY
        let raw = abs(horizontal) > abs(vertical) ? -horizontal : vertical
        guard raw != 0 else { return }
        let direction = raw < 0 ? 1 : -1
        if direction != wheelDirection { wheelAccumulator = 0 }
        wheelDirection = direction
        wheelAccumulator += abs(raw)
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 28 : 2
        guard wheelAccumulator >= threshold,
              Date().timeIntervalSince(lastWheelFlip) >= 0.18 else { return }
        wheelAccumulator = 0
        lastWheelFlip = Date()

        if displayedSelection != nil {
            let pageCount = folderPageCount
            let destination = max(0, min(folderPage + direction, pageCount - 1))
            guard destination != folderPage else { return }
            folderPage = destination
            reloadCells(animated: true)
        } else {
            onSwitchPage?(direction)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, displayedSelection != nil {
            closeFolder(animated: true)
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = cellIndex(at: point) else { return nil }
        contextIndex = index
        let menu = NSMenu()
        if let selection = displayedSelection,
           let folder = displayedFolder,
           folder.apps.indices.contains(index) {
            menu.addItem(withTitle: isChinese ? "移出文件夹" : "Move Out",
                         action: #selector(contextMoveOut), keyEquivalent: "")
            menu.addItem(withTitle: isChinese ? "从布局移除" : "Remove from Layout",
                         action: #selector(contextRemoveFolderApp), keyEquivalent: "")
            menu.items.forEach { $0.target = self }
            _ = selection
        } else if nodes.indices.contains(index) {
            if case .folder = nodes[index] {
                menu.addItem(withTitle: isChinese ? "打开文件夹" : "Open Folder",
                             action: #selector(contextOpenFolder), keyEquivalent: "")
            }
            menu.addItem(withTitle: isChinese ? "从布局移除" : "Remove from Layout",
                         action: #selector(contextRemoveNode), keyEquivalent: "")
            menu.items.forEach { $0.target = self }
        }
        return menu.items.isEmpty ? nil : menu
    }

    @objc private func contextOpenFolder() {
        guard let index = contextIndex, nodes.indices.contains(index), case .folder(let folder) = nodes[index] else { return }
        displayedSelection = FolderSelection(page: pageIndex, index: index)
        displayedFolder = folder
        revealFolder(animated: true)
        reloadCells(animated: false)
        onOpenFolder?(pageIndex, index)
    }

    @objc private func contextRemoveNode() {
        guard let index = contextIndex else { return }
        onRemoveNode?(pageIndex, index)
    }

    @objc private func contextMoveOut() {
        guard let selection = displayedSelection, let index = contextIndex,
              let folder = displayedFolder, folder.apps.indices.contains(index) else { return }
        onMoveFolderAppOut?(selection, folder.apps[index].bundleID)
    }

    @objc private func contextRemoveFolderApp() {
        guard let index = contextIndex, let folder = displayedFolder, folder.apps.indices.contains(index) else { return }
        onRemoveBundleID?(folder.apps[index].bundleID)
    }

    private var folderPanelFrame: CGRect {
        let horizontal = max(42, bounds.width * 0.10)
        let vertical = max(34, bounds.height * 0.09)
        return bounds.insetBy(dx: horizontal, dy: vertical)
    }

    private var folderPageCount: Int {
        max(1, Int(ceil(Double(displayedFolder?.apps.count ?? 0) / Double(folderItemsPerPage))))
    }

    private func updateFolderControls() {
        folderName.updateDisplayedValue(displayedFolder?.name ?? "")
        folderPage = min(folderPage, folderPageCount - 1)
        folderPageLabel.stringValue = folderPageCount > 1 ? "\(folderPage + 1) / \(folderPageCount)" : ""
    }

    private func revealFolder(animated: Bool) {
        updateFolderControls()
        backdrop.isHidden = false
        folderPanel.isHidden = false
        folderName.isHidden = false
        folderPageLabel.isHidden = false
        if !animated {
            backdrop.alphaValue = 1
            folderPanel.alphaValue = 1
            folderName.alphaValue = 1
            folderPageLabel.alphaValue = 1
            return
        }
        backdrop.alphaValue = 0
        folderPanel.alphaValue = 0
        folderName.alphaValue = 0
        folderPageLabel.alphaValue = 0
        folderPanel.layer?.setAffineTransform(CGAffineTransform(scaleX: 0.96, y: 0.96))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            backdrop.animator().alphaValue = 1
            folderPanel.animator().alphaValue = 1
            folderName.animator().alphaValue = 1
            folderPageLabel.animator().alphaValue = 1
            folderPanel.layer?.setAffineTransform(.identity)
        }
    }

    private func concealFolder(animated: Bool) {
        guard !folderPanel.isHidden else { return }
        let finish = { [weak self] in
            guard let self else { return }
            self.backdrop.isHidden = true
            self.folderPanel.isHidden = true
            self.folderName.isHidden = true
            self.folderPageLabel.isHidden = true
            self.backdrop.alphaValue = 0
            self.folderPanel.alphaValue = 0
        }
        if !animated {
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            backdrop.animator().alphaValue = 0
            folderPanel.animator().alphaValue = 0
            folderName.animator().alphaValue = 0
            folderPageLabel.animator().alphaValue = 0
        } completionHandler: { DispatchQueue.main.async(execute: finish) }
    }

    private func closeFolder(animated: Bool) {
        guard displayedSelection != nil else { return }
        folderName.finishEditing(commit: true, restoreFocus: false)
        folderHoverTimer?.invalidate()
        displayedSelection = nil
        displayedFolder = nil
        folderPage = 0
        concealFolder(animated: animated)
        reloadCells(animated: false)
        if animated {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in self?.onCloseFolder?() }
        } else {
            onCloseFolder?()
        }
    }

    private func reloadCells(animated: Bool) {
        while mainCells.count < nodes.count {
            let cell = NativeLaunchpadCellView(frame: .zero)
            addSubview(cell, positioned: .below, relativeTo: backdrop)
            mainCells.append(cell)
        }
        for (index, cell) in mainCells.enumerated() {
            guard nodes.indices.contains(index) else {
                cell.isHidden = true
                continue
            }
            cell.isHidden = false
            let node = nodes[index]
            cell.configure(node: node, index: index, overflow: index >= 35,
                           missing: node.apps.contains { !installedIDs.contains($0.bundleID) }, iconURL: iconURL)
        }

        let folderRequired = visibleFolderItemCount
        while folderCells.count < folderRequired {
            let cell = NativeLaunchpadCellView(frame: .zero)
            addSubview(cell, positioned: .above, relativeTo: folderPanel)
            folderCells.append(cell)
        }
        for (slot, cell) in folderCells.enumerated() {
            guard let folder = displayedFolder, displayedSelection != nil, slot < folderRequired else {
                cell.isHidden = true
                continue
            }
            let absoluteIndex = folderPage * folderItemsPerPage + slot
            guard folder.apps.indices.contains(absoluteIndex) else { cell.isHidden = true; continue }
            cell.isHidden = false
            let app = folder.apps[absoluteIndex]
            cell.configure(app: app, index: absoluteIndex,
                           missing: !installedIDs.contains(app.bundleID), iconURL: iconURL)
        }
        layoutCells(animated: animated)
        if let preview = dragPreview { addSubview(preview, positioned: .above, relativeTo: nil) }
    }

    private var visibleFolderItemCount: Int {
        guard let folder = displayedFolder, displayedSelection != nil else { return 0 }
        let start = folderPage * folderItemsPerPage
        return max(0, min(folderItemsPerPage, folder.apps.count - start))
    }

    private func layoutCells(animated: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let mainFrames = mainFrames(count: nodes.count)
        var mainSlots = Dictionary(uniqueKeysWithValues: nodes.indices.map { ($0, $0) })
        if displayedSelection == nil,
           case .main(let drag, _) = dragOrigin,
           case .insertion(let requested) = mainDropTarget {
            var order = Array(nodes.indices)
            if drag.page == pageIndex, order.contains(drag.index) {
                order.removeAll { $0 == drag.index }
                var destination = requested
                if drag.index < destination { destination -= 1 }
                destination = max(0, min(destination, order.count))
                order.insert(drag.index, at: destination)
            } else {
                order.insert(-1, at: max(0, min(requested, order.count)))
            }
            mainSlots = [:]
            for (slot, index) in order.enumerated() where index >= 0 { mainSlots[index] = slot }
        }

        var folderSlots: [Int: Int] = [:]
        if let folder = displayedFolder, displayedSelection != nil {
            let start = folderPage * folderItemsPerPage
            var order = Array(start..<min(start + folderItemsPerPage, folder.apps.count))
            if case .folder(let selection, let source, _) = dragOrigin,
               selection == displayedSelection,
               order.contains(source), let requested = folderDropIndex {
                order.removeAll { $0 == source }
                var destination = requested
                if source < destination { destination -= 1 }
                destination = max(start, min(destination, start + order.count))
                order.insert(source, at: destination - start)
            } else if case .main = dragOrigin, let requested = folderDropIndex {
                order.insert(-1, at: max(0, min(requested - start, order.count)))
            }
            for (slot, index) in order.enumerated() where index >= 0 { folderSlots[index] = slot }
        }

        let changes = {
            for cell in self.mainCells where !cell.isHidden {
                let slot = mainSlots[cell.representedIndex] ?? cell.representedIndex
                guard mainFrames.indices.contains(slot) else { continue }
                cell.frame = mainFrames[slot]
                cell.alphaValue = self.shouldHideMainSource(cell.representedIndex) ? 0 : 1
                cell.layer?.setAffineTransform(.identity)
                let combineIndex: Int? = {
                    guard self.displayedSelection == nil,
                          case .combine(let index) = self.mainDropTarget else { return nil }
                    return index
                }()
                cell.setDropHighlighted(combineIndex == cell.representedIndex, combine: true)
            }
            let folderFrames = self.folderFrames()
            for cell in self.folderCells where !cell.isHidden {
                let slot = folderSlots[cell.representedIndex] ?? (cell.representedIndex % self.folderItemsPerPage)
                guard folderFrames.indices.contains(slot) else { continue }
                cell.frame = folderFrames[slot]
                cell.alphaValue = self.shouldHideFolderSource(cell.representedIndex) ? 0 : 1
                cell.layer?.setAffineTransform(.identity)
                cell.setDropHighlighted(false)
            }
        }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.allowsImplicitAnimation = true
                changes()
            }
        } else {
            changes()
        }
    }

    private func mainFrames(count: Int) -> [CGRect] {
        let columns = 7
        let rows = max(5, Int(ceil(Double(max(count, 1)) / Double(columns))))
        let content = bounds.insetBy(dx: 24, dy: 16)
        let cellWidth = content.width / CGFloat(columns)
        let cellHeight = content.height / CGFloat(rows)
        return (0..<max(count, 1)).map { index in
            let row = index / columns
            let column = index % columns
            return CGRect(x: content.minX + CGFloat(column) * cellWidth + 5,
                          y: content.minY + CGFloat(row) * cellHeight + 3,
                          width: max(56, cellWidth - 10),
                          height: max(70, cellHeight - 6))
        }
    }

    private func folderFrames() -> [CGRect] {
        let columns = 5
        let rows = 4
        let panel = folderPanelFrame
        let content = CGRect(x: panel.minX + 22, y: panel.minY + 62,
                             width: panel.width - 44, height: panel.height - 102)
        let cellWidth = content.width / CGFloat(columns)
        let cellHeight = content.height / CGFloat(rows)
        return (0..<folderItemsPerPage).map { index in
            let row = index / columns
            let column = index % columns
            return CGRect(x: content.minX + CGFloat(column) * cellWidth + 5,
                          y: content.minY + CGFloat(row) * cellHeight + 3,
                          width: max(56, cellWidth - 10),
                          height: max(70, cellHeight - 6))
        }
    }

    private func cellIndex(at point: CGPoint) -> Int? {
        activeCells.first(where: { !$0.isHidden && $0.frame.contains(point) })?.representedIndex
    }

    private func beginDrag(at index: Int) {
        let origin: DragOrigin?
        if let selection = displayedSelection, let folder = displayedFolder, folder.apps.indices.contains(index) {
            origin = .folder(selection, index, folder.apps[index])
        } else if nodes.indices.contains(index) {
            origin = .main(LayoutDragItem(page: pageIndex, index: index), nodes[index])
        } else {
            origin = nil
        }
        guard let origin else { return }
        dragOrigin = origin
        let preview = NativeLaunchpadCellView(frame: CGRect(x: pointer.x - 55, y: pointer.y - 55, width: 110, height: 110))
        switch origin {
        case .main(_, let node):
            preview.configure(node: node, index: -1, overflow: false,
                              missing: node.apps.contains { !installedIDs.contains($0.bundleID) }, iconURL: iconURL)
        case .folder(_, _, let app):
            preview.configure(app: app, index: -1, missing: !installedIDs.contains(app.bundleID), iconURL: iconURL)
        }
        preview.alphaValue = 0.92
        preview.wantsLayer = true
        preview.layer?.shadowColor = NSColor.black.cgColor
        preview.layer?.shadowOpacity = 0.22
        preview.layer?.shadowRadius = 14
        preview.layer?.setAffineTransform(CGAffineTransform(scaleX: 1.06, y: 1.06))
        addSubview(preview, positioned: .above, relativeTo: nil)
        dragPreview = preview
        updateDragPreview(at: pointer)
        layoutCells(animated: true)
    }

    private func updateDragPreview(at point: CGPoint) {
        pointer = point
        dragPreview?.frame.origin = CGPoint(x: point.x - (dragPreview?.frame.width ?? 0) / 2,
                                            y: point.y - (dragPreview?.frame.height ?? 0) / 2)
        if displayedSelection != nil {
            folderHoverTimer?.invalidate()
            mainDropTarget = nil
            let target = folderInsertionTarget(at: point)
            if target != folderDropIndex {
                folderDropIndex = target
                layoutCells(animated: true)
            }
        } else {
            folderDropIndex = nil
            let target = mainTarget(at: point)
            if target != mainDropTarget {
                mainDropTarget = target
                layoutCells(animated: true)
                scheduleFolderRevealIfNeeded(target)
            }
            updateEdgeFlip(at: point)
        }
    }

    private func mainTarget(at point: CGPoint) -> MainDropTarget? {
        guard case .main(let source, let sourceNode) = dragOrigin else { return nil }
        if let target = cellIndex(at: point), nodes.indices.contains(target),
           !(source.page == pageIndex && target == source.index) {
            let frame = mainCells.first(where: { $0.representedIndex == target })?.frame ?? .zero
            let centerZone = frame.insetBy(dx: frame.width * 0.27, dy: frame.height * 0.22)
            if centerZone.contains(point), case .app = sourceNode {
                switch nodes[target] {
                case .app, .folder: return .combine(target)
                }
            }
            return .insertion(point.x < frame.midX ? target : target + 1)
        }
        let frames = mainFrames(count: max(nodes.count + 1, 1))
        if let slot = frames.firstIndex(where: { $0.contains(point) }) {
            return .insertion(min(slot, nodes.count))
        }
        return nil
    }

    private func folderInsertionTarget(at point: CGPoint) -> Int? {
        guard folderPanelFrame.contains(point), let folder = displayedFolder else { return nil }
        let start = folderPage * folderItemsPerPage
        if let target = cellIndex(at: point), folder.apps.indices.contains(target) {
            let frame = folderCells.first(where: { $0.representedIndex == target })?.frame ?? .zero
            return point.x < frame.midX ? target : target + 1
        }
        let frames = folderFrames()
        if let slot = frames.firstIndex(where: { $0.contains(point) }) {
            return min(start + slot, folder.apps.count)
        }
        return min(start + folderItemsPerPage, folder.apps.count)
    }

    private func scheduleFolderRevealIfNeeded(_ target: MainDropTarget?) {
        folderHoverTimer?.invalidate()
        guard case .combine(let index) = target,
              case .main(_, let node) = dragOrigin,
              case .app = node,
              nodes.indices.contains(index),
              case .folder(let folder) = nodes[index] else { return }
        folderHoverTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            guard let self, self.mainDropTarget == .combine(index), self.dragOrigin != nil else { return }
            let selection = FolderSelection(page: self.pageIndex, index: index)
            self.displayedSelection = selection
            self.displayedFolder = folder
            self.folderPage = 0
            self.mainDropTarget = nil
            self.revealFolder(animated: true)
            self.reloadCells(animated: false)
            self.onOpenFolder?(self.pageIndex, index)
            self.updateDragPreview(at: self.pointer)
        }
        if let folderHoverTimer { RunLoop.main.add(folderHoverTimer, forMode: .common) }
    }

    private func updateEdgeFlip(at point: CGPoint) {
        let edge: CGFloat = 42
        let direction: Int
        if point.x < edge { direction = -1 }
        else if point.x > bounds.width - edge { direction = 1 }
        else { direction = 0 }
        guard direction != edgeFlipDirection else { return }
        edgeFlipTimer?.invalidate()
        edgeFlipTimer = nil
        edgeFlipDirection = direction
        guard direction != 0 else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.48, repeats: false) { [weak self] _ in
            guard let self, self.dragOrigin != nil, self.edgeFlipDirection == direction else { return }
            self.onSwitchPage?(direction)
            self.edgeFlipDirection = 0
            self.edgeFlipTimer = nil
        }
        edgeFlipTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func finishDrag() {
        folderHoverTimer?.invalidate()
        edgeFlipTimer?.invalidate()
        defer { clearDragState() }
        guard let origin = dragOrigin else { return }

        if let selection = displayedSelection {
            let insertion = folderDropIndex ?? displayedFolder?.apps.count ?? 0
            switch origin {
            case .main(let drag, let node):
                if case .app = node { _ = onMoveIntoFolder?(drag, selection, insertion) }
            case .folder(let sourceSelection, let source, _):
                if sourceSelection == selection { onReorderFolder?(selection, source, insertion) }
            }
            return
        }

        guard case .main(let drag, _) = origin else { return }
        switch mainDropTarget {
        case .combine(let target):
            onCombineNode?(drag, pageIndex, target)
        case .insertion(let destination):
            let normalized = destination - ((drag.page == pageIndex && drag.index < destination) ? 1 : 0)
            if drag.page != pageIndex || normalized != drag.index {
                onMoveNode?(drag, pageIndex, destination)
            }
        case nil:
            break
        }
    }

    private func clearDragState() {
        dragPreview?.removeFromSuperview()
        dragPreview = nil
        dragOrigin = nil
        mainDropTarget = nil
        folderDropIndex = nil
        folderHoverTimer?.invalidate()
        folderHoverTimer = nil
        edgeFlipTimer?.invalidate()
        edgeFlipTimer = nil
        edgeFlipDirection = 0
        reloadCells(animated: true)
    }

    private func resetPressedCell() {
        pressedIndex = nil
        for cell in mainCells + folderCells { cell.layer?.setAffineTransform(.identity) }
    }

    private func shouldHideMainSource(_ index: Int) -> Bool {
        guard case .main(let drag, _) = dragOrigin else { return false }
        return drag.page == pageIndex && drag.index == index
    }

    private func shouldHideFolderSource(_ index: Int) -> Bool {
        guard case .folder(let selection, let source, _) = dragOrigin else { return false }
        return displayedSelection == selection && source == index
    }

    private func appFromDragOrigin() -> AppNode? {
        switch dragOrigin {
        case .main(_, let node):
            if case .app(let app) = node { return app }
            return nil
        case .folder(_, _, let app): return app
        case nil: return nil
        }
    }

    private func applyLocalFolderExtraction(selection: FolderSelection, sourceIndex: Int, app: AppNode) {
        guard nodes.indices.contains(selection.index),
              case .folder(var folder) = nodes[selection.index],
              folder.apps.indices.contains(sourceIndex) else { return }
        var apps = folder.apps
        apps.remove(at: sourceIndex)
        folder.pages = [apps]
        if apps.isEmpty {
            nodes.remove(at: selection.index)
        } else {
            nodes[selection.index] = .folder(folder)
        }
        nodes.append(.app(app))
    }
}

struct NativeLaunchpadGrid: NSViewRepresentable {
    @ObservedObject var store: EditorStore

    func makeNSView(context: Context) -> NativeLaunchpadGridView {
        let view = NativeLaunchpadGridView(frame: .zero)
        view.onSwitchPage = { [weak store] offset in store?.switchPage(by: offset) }
        view.onOpenFolder = { [weak store] page, index in store?.openFolder(page: page, index: index) }
        view.onCloseFolder = { [weak store] in store?.closeFolder() }
        view.onMoveNode = { [weak store] drag, page, destination in
            store?.moveNode(drag, toPage: page, before: destination)
            store?.clearNodeDropPreview(endDrag: true)
        }
        view.onCombineNode = { [weak store] drag, page, target in
            store?.dropNode(drag, onPage: page, targetIndex: target, combineApps: true)
            store?.clearNodeDropPreview(endDrag: true)
        }
        view.onMoveIntoFolder = { [weak store] drag, selection, destination in
            store?.moveNodeIntoFolder(drag, selection: selection, at: destination) ?? false
        }
        view.onReorderFolder = { [weak store] selection, source, destination in
            store?.reorderFolder(page: selection.page, index: selection.index, from: source, to: destination)
            store?.finishFolderDrag()
        }
        view.onExtractFolderApp = { [weak store] selection, index in
            guard let store else { return nil }
            store.beginFolderDrag(selection: selection, index: index)
            guard store.extractFolderDragToPage() else { return nil }
            return store.activeNodeDrag
        }
        view.onRenameFolder = { [weak store] selection, name in
            store?.updateFolder(page: selection.page, index: selection.index) { $0.name = name }
        }
        view.onRemoveNode = { [weak store] page, index in store?.removeNode(page: page, index: index) }
        view.onMoveFolderAppOut = { [weak store] selection, bundleID in
            store?.moveOutOfFolder(page: selection.page, index: selection.index, bundleID: bundleID)
        }
        view.onRemoveBundleID = { [weak store] bundleID in store?.removeBundleID(bundleID) }
        return view
    }

    func updateNSView(_ view: NativeLaunchpadGridView, context: Context) {
        let pages = store.layout?.pages ?? []
        let page = pages.indices.contains(store.currentPage) ? pages[store.currentPage] : []
        view.update(page: store.currentPage,
                    nodes: page,
                    selection: store.folderSelection,
                    installedIDs: store.installedIDs,
                    isChinese: store.isChinese,
                    iconURL: { [weak store] bundleID in store?.iconURL(for: bundleID) })
        prefetchAdjacentPageIcons(in: pages)
    }

    private func prefetchAdjacentPageIcons(in pages: [[LayoutNode]]) {
        for pageIndex in [store.currentPage - 1, store.currentPage + 1]
        where pages.indices.contains(pageIndex) {
            for node in pages[pageIndex] {
                let apps: [AppNode]
                switch node {
                case .app(let app): apps = [app]
                case .folder(let folder): apps = Array(folder.apps.prefix(9))
                }
                for app in apps {
                    NativeIconCache.shared.image(
                        for: app.bundleID,
                        url: store.iconURL(for: app.bundleID)
                    ) { _ in }
                }
            }
        }
    }
}
