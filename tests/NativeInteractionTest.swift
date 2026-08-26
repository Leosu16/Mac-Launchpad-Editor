import AppKit
import CoreGraphics

@main
enum NativeInteractionTest {
    @MainActor
    static func main() {
        let view = NativeLaunchpadGridView(frame: CGRect(x: 0, y: 0, width: 900, height: 620))
        let apps = (0..<35).map {
            LayoutNode.app(AppNode(bundleID: "example.app.\($0)", title: "App \($0)"))
        }
        view.update(page: 0, nodes: apps, selection: nil, installedIDs: [], isChinese: false) { _ in nil }
        view.layoutSubtreeIfNeeded()

        precondition(!containsScrollView(view), "The launchpad canvas must not contain a vertical scroll view")

        var pageOffset: Int?
        view.onSwitchPage = { pageOffset = $0 }
        guard let event = scrollEvent(deltaY: -3) else {
            preconditionFailure("Could not create a wheel event")
        }
        view.scrollWheel(with: event)
        precondition(pageOffset == 1, "A downward wheel gesture must request the next page")

        verifyFolderHoverHandoff()
        verifyFolderNameEditing()

        print("Native interaction test passed.")
    }

    @MainActor
    private static func verifyFolderNameEditing() {
        _ = NSApplication.shared
        let app = AppNode(bundleID: "example.folder.app", title: "Folder App")
        let folder = FolderNode(name: "Original Folder", pages: [[app]])
        let selection = FolderSelection(page: 0, index: 0)
        let view = NativeLaunchpadGridView(frame: CGRect(x: 0, y: 0, width: 900, height: 620))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 900, height: 620),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        view.update(
            page: 0,
            nodes: [.folder(folder)],
            selection: selection,
            installedIDs: [app.bundleID],
            isChinese: false
        ) { _ in nil }
        view.layoutSubtreeIfNeeded()

        guard let field = editableTextField(in: view) as? CommitTextField else {
            preconditionFailure("An open folder must expose an editable name field")
        }
        let titlePoint = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: view)
        let windowDeliveredPoint = CGPoint(x: titlePoint.x, y: view.bounds.height - titlePoint.y)
        precondition(
            view.hitTest(windowDeliveredPoint) === field,
            "A window-dispatched click on the folder title must reach its editor"
        )

        click(field)
        precondition(field.isEditingName, "Clicking the folder title must enter the rename state")
        guard let editor = field.currentEditor() as? NSTextView else {
            preconditionFailure("Clicking the folder title must begin editing")
        }
        precondition(editor.delegate === field, "The folder title must own its field editor commands")
        precondition(
            editor.selectedRange() == NSRange(location: 0, length: "Original Folder".utf16.count),
            "Clicking the folder title must select its complete name"
        )

        editor.string = "Unsaved Draft"
        view.update(
            page: 0,
            nodes: [.folder(folder)],
            selection: selection,
            installedIDs: [app.bundleID],
            isChinese: false
        ) { _ in nil }
        precondition(field.isEditingName, "A layout refresh must keep the rename state active")
        precondition(editor.string == "Unsaved Draft", "A layout refresh must not overwrite a name being edited")

        var committedNames: [String] = []
        view.onRenameFolder = { _, name in committedNames.append(name) }
        precondition(
            field.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))),
            "The folder title must handle the Escape command"
        )
        precondition(committedNames.isEmpty, "Escape must cancel a folder rename")
        precondition(field.stringValue == "Original Folder", "Escape must restore the original folder name")

        click(field)
        guard let enterEditor = field.currentEditor() as? NSTextView else {
            preconditionFailure("The folder title must remain editable after canceling")
        }
        enterEditor.string = "Renamed Folder"
        precondition(
            field.control(field, textView: enterEditor, doCommandBy: #selector(NSResponder.insertNewline(_:))),
            "The folder title must handle the Enter command"
        )
        precondition(committedNames == ["Renamed Folder"], "Enter must save a folder rename exactly once")
        precondition(window.firstResponder === view, "Saving a folder rename must return focus to the layout")

        let renamedFolder = FolderNode(name: "Renamed Folder", pages: [[app]])
        view.update(
            page: 0,
            nodes: [.folder(renamedFolder)],
            selection: selection,
            installedIDs: [app.bundleID],
            isChinese: false
        ) { _ in nil }
        click(field)
        guard let outsideEditor = field.currentEditor() as? NSTextView else {
            preconditionFailure("The updated folder title must remain editable")
        }
        outsideEditor.string = "Clicked Outside"
        click(view, at: CGPoint(x: 10, y: 10))
        precondition(
            committedNames == ["Renamed Folder", "Clicked Outside"],
            "Clicking outside the title must save the folder rename"
        )
    }

    @MainActor
    private static func verifyFolderHoverHandoff() {
        _ = NSApplication.shared
        let source = AppNode(bundleID: "example.source", title: "Source")
        let folderApp = AppNode(bundleID: "example.folder.app", title: "Folder App")
        let view = NativeLaunchpadGridView(frame: CGRect(x: 0, y: 0, width: 900, height: 620))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 900, height: 620),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        view.update(
            page: 0,
            nodes: [.app(source), .folder(FolderNode(name: "Folder", pages: [[folderApp]]))],
            selection: nil,
            installedIDs: [],
            isChinese: false
        ) { _ in nil }
        view.layoutSubtreeIfNeeded()

        var opened = false
        var closed = false
        view.onOpenFolder = { _, _ in opened = true }
        view.onCloseFolder = { closed = true }

        view.mouseDown(with: mouseEvent(.leftMouseDown, at: CGPoint(x: 85, y: 75), in: view))
        view.mouseDragged(with: mouseEvent(.leftMouseDragged, at: CGPoint(x: 207, y: 75), in: view))
        RunLoop.main.run(until: Date().addingTimeInterval(0.55))
        precondition(opened, "Hovering a dragged app over a folder must open the folder")

        view.mouseDragged(with: mouseEvent(.leftMouseDragged, at: CGPoint(x: 20, y: 300), in: view))
        precondition(closed, "Dragging the same app back outside must close the folder")
        view.mouseUp(with: mouseEvent(.leftMouseUp, at: CGPoint(x: 20, y: 300), in: view))
    }

    private static func containsScrollView(_ view: NSView) -> Bool {
        if view is NSScrollView { return true }
        return view.subviews.contains(where: containsScrollView)
    }

    private static func editableTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, !field.isHidden { return field }
        return view.subviews.lazy.compactMap(editableTextField).first
    }

    private static func click(_ view: NSView) {
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        click(view, at: center)
    }

    private static func click(_ view: NSView, at point: CGPoint) {
        view.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: view))
        view.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: view))
    }

    private static func scrollEvent(deltaY: Int32) -> NSEvent? {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: deltaY,
            wheel2: 0,
            wheel3: 0
        ) else { return nil }
        return NSEvent(cgEvent: event)
    }

    private static func mouseEvent(_ type: NSEvent.EventType,
                                   at point: CGPoint,
                                   in view: NSView) -> NSEvent {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: view.convert(point, to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else {
            preconditionFailure("Could not create mouse event")
        }
        return event
    }

}
