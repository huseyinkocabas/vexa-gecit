import AppKit
import SwiftUI
import GecitCore

@main
struct GecitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Geçit", id: "main") {
            MainView()
                .environmentObject(delegate.model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra {
            PanelView()
                .environmentObject(delegate.model)
        } label: {
            Image(systemName: delegate.model.state.menuSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Created eagerly so the menu bar item and the window share one model.
    @MainActor lazy var model: AppModel = {
        #if DEBUG
        if Onizleme.outputDir != nil { return AppModel(sideEffects: false) }
        #endif
        return AppModel()
    }()

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if MainActor.assumeIsolated({ Onizleme.outputDir != nil }) { return }
        #endif
        // Single instance: hand over to the copy that is already running.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? Gecit.bundleID)
            .filter { $0 != NSRunningApplication.current }
        if let other = others.first {
            other.activate()
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        MainActor.assumeIsolated {
            if let dir = Onizleme.outputDir { Onizleme.run(dir: dir) }
        }
        #endif
        _ = MainActor.assumeIsolated { model }
    }

    /// Closing the window keeps the connection; the app stays in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            let restored = await model.shutdownForQuit()
            sender.reply(toApplicationShouldTerminate: restored)
        }
        return .terminateLater
    }
}

