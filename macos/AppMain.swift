import AppKit
import SwiftUI

private let productName = "Mac Launchpad Editor"

final class AppLifecycle: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        BackendManager.shared.stop()
    }
}

@main
struct MacLaunchpadEditorApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle
    @StateObject private var store = EditorStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .defaultSize(width: 1480, height: 920)
        .windowResizability(.contentMinSize)
        .windowToolbarLabelStyle(fixed: .titleAndIcon)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(store.text("About Mac Launchpad Editor", "关于 Mac Launchpad Editor")) {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: productName,
                        .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                        .credits: NSAttributedString(string: store.text(
                            "A native editor for the legacy macOS Launchpad database.",
                            "macOS 原生遗留 Launchpad 数据库布局编辑器。"
                        ))
                    ])
                }
            }
            CommandGroup(replacing: .undoRedo) {
                Button(store.text("Undo", "撤销")) { store.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!store.canUndo)
                Button(store.text("Redo", "重做")) { store.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!store.canRedo)
            }
            CommandMenu(store.text("Layout", "布局")) {
                Button(store.text("New Page", "新建页面")) { store.addPage() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button(store.text("Manual Backup", "立即备份")) { Task { await store.createBackup() } }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                Divider()
                Button(store.text("Apply to Native Database…", "应用到原生数据库…")) {
                    store.requestApply()
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(store.layout == nil || store.isBusy)
            }
        }
    }
}
