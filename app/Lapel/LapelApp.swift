import LapelKit
import SwiftUI

@main
struct LapelApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("Library", id: "library") {
            LibraryWindow()
                .environment(model)
                .frame(minWidth: 560, minHeight: 400)
        }
        .defaultSize(width: 900, height: 600)
        .commands { LapelCommands(model: model) }
    }
}

struct LapelCommands: Commands {
    let model: AppModel
    @AppStorage("isToolbarShown") private var isToolbarShown = true

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add to Button…", systemImage: "plus") { model.isChoosingFiles = true }
                .keyboardShortcut("o")
                .disabled(!model.canChange)
        }
        // ToolbarCommands says "Show Toolbar" even while the toolbar is visible.
        CommandGroup(replacing: .toolbar) {
            Button(isToolbarShown ? "Hide Toolbar" : "Show Toolbar") {
                // toolbarVisibility(_:for:) would hide the window's close button too.
                guard let window = NSApp.mainWindow, let toolbar = window.toolbar else { return }
                window.toggleToolbarShown(nil)
                isToolbarShown = toolbar.isVisible
            }
                .keyboardShortcut("t", modifiers: [.command, .option])
            Button("Customize Toolbar…") {
                NSApp.sendAction(#selector(NSWindow.runToolbarCustomizationPalette(_:)), to: nil, from: nil)
            }
            .disabled(!isToolbarShown)
            Divider()
        }
        InspectorCommands()
        CommandMenu("Button") {
            Button("Show on Button", systemImage: "eye") { model.showSelection() }
                .keyboardShortcut(.return)
                .disabled(!model.canShowSelection)
            Divider()
            Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }
                .keyboardShortcut("r")
                .disabled(!model.canChange)
            Divider()
            switch model.phase {
            case .disconnected:
                Button("Connect", systemImage: "antenna.radiowaves.left.and.right") { model.connect() }
                    .keyboardShortcut("k")
            case .searching:
                Button("Stop Searching", systemImage: "xmark") { model.disconnect() }
                    .keyboardShortcut("k")
            case .loading, .connected:
                Button("Disconnect", systemImage: "xmark") { model.disconnect() }
                    .keyboardShortcut("k")
                    .disabled(model.upload != nil)
            }
        }
        CommandGroup(replacing: .help) {
            Link("Lapel Help", destination: URL(string: "https://github.com/wildeep/beam-button/blob/main/app/README.md")!)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        guard let upload = model.upload else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop adding “\(upload.name)” and quit?"
        alert.informativeText = "Lapel finishes the current step, and then removes the unfinished item from the button."
        alert.addButton(withTitle: "Stop and Quit")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else {
            // Closing the window also asks to quit, so bring it back.
            NSApp.windows.first { $0.identifier?.rawValue == "library" }?.makeKeyAndOrderFront(nil)
            return .terminateCancel
        }
        Task {
            await model.stopUploads()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
