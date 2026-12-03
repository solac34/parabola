import AppKit
import ParabolaCore
import SwiftUI

struct ParabolaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("Parabola", id: "main") {
            MainView()
                .environment(model)
                .tint(Brand.cobalt)
                .frame(minWidth: 960, minHeight: 580)
        }
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(after: .appInfo) { SetupMenuItem() }
            CommandGroup(replacing: .newItem) {
                Button("Quick add") { QuickAddPanel.shared.show(model: model) }
                    .keyboardShortcut("n")
            }
            CommandGroup(after: .toolbar) {
                Button("Reload tasks") { model.reload() }
                    .keyboardShortcut("r")
            }
        }

        Window("Set Up Parabola", id: "setup") {
            SetupView()
                .environment(model)
                .tint(Brand.cobalt)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        MenuBarExtra {
            MenuBarContent().environment(model)
        } label: {
            let count = model.needsYou.count
            Image(nsImage: Brand.menuBarImage())
            if count > 0 { Text("\(count)") }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from a terminal with `swift run`, the process is not an app until told so.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        hotKey = HotKey { QuickAddPanel.shared.show(model: AppModel.shared) }
    }

    /// Closing the window keeps the menu bar item and the quick add shortcut alive.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
