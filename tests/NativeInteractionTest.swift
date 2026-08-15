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

        print("Native interaction test passed.")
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
