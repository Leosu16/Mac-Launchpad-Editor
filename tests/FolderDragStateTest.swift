import Foundation

@main
enum FolderDragStateTest {
    @MainActor
    static func main() {
        let store = EditorStore()
        let first = AppNode(bundleID: "example.first", title: "First")
        let second = AppNode(bundleID: "example.second", title: "Second")
        let outside = AppNode(bundleID: "example.outside", title: "Outside")

        store.layout = LaunchpadLayout(
            rows: 5,
            columns: 7,
            iconScale: 1,
            paddingScale: 1,
            pages: [[.folder(FolderNode(name: "Test", pages: [[first, second]])), .app(outside)]]
        )
        let selection = FolderSelection(page: 0, index: 0)
        store.folderSelection = selection
        store.beginFolderDrag(selection: selection, index: 0)

        precondition(store.extractFolderDragToPage())
        precondition(store.folderSelection == nil)
        precondition(store.folderDragSource == nil)
        precondition(store.activeNodeDrag == LayoutDragItem(page: 0, index: 2))
        guard let page = store.layout?.pages[0], page.count == 3,
              case .folder(let remainingFolder) = page[0],
              remainingFolder.apps.map(\.bundleID) == [second.bundleID],
              case .app(let movedApp) = page[2], movedApp.bundleID == first.bundleID else {
            preconditionFailure("Moving an app out of a populated folder produced an invalid layout")
        }

        store.layout = LaunchpadLayout(
            rows: 5,
            columns: 7,
            iconScale: 1,
            paddingScale: 1,
            pages: [[.folder(FolderNode(name: "Single", pages: [[first]]))]]
        )
        store.activeNodeDrag = nil
        let singleSelection = FolderSelection(page: 0, index: 0)
        store.folderSelection = singleSelection
        store.beginFolderDrag(selection: singleSelection, index: 0)

        precondition(store.extractFolderDragToPage())
        guard let singlePage = store.layout?.pages[0], singlePage.count == 1,
              case .app(let onlyApp) = singlePage[0], onlyApp.bundleID == first.bundleID else {
            preconditionFailure("Moving the last app out of a folder did not remove the empty folder")
        }
        precondition(store.activeNodeDrag == LayoutDragItem(page: 0, index: 0))

        print("Folder drag state test passed.")
    }
}
