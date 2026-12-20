import AppKit
import SwiftUI
import GecitCore

@main
struct GecitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Vexa Geçit", id: "main") {
            MainView()
                .environmentObject(delegate.model)
                .modifier(CaptureOpenWindow())
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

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
    /// Menü çubuğu simgesi ve balonu (oklu panel).
    @MainActor private var statusBar: StatusBarController?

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
        MainActor.assumeIsolated {
            #if DEBUG
            if Onizleme.outputDir != nil { return }
            #endif
            statusBar = StatusBarController(model: model)
        }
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

/// Ana pencere açıldığında SwiftUI'nin pencere açma eylemini saklar (balondaki "Pencereyi aç" için).
private struct CaptureOpenWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { MainWindow.openAction = openWindow }
    }
}
