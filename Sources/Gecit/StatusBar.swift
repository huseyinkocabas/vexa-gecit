import AppKit
import Combine
import SwiftUI

/// Menü çubuğu simgesi ve açtığı oklu balon (NSPopover). Balon simgenin altında ortalanır;
/// dışarı tıklayınca kapanır. İçerik `PanelView`'dur.
@MainActor
final class StatusBarController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var stateWatch: AnyCancellable?

    init(model: AppModel) {
        super.init()
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 360, height: 560)
        popover.contentViewController = NSHostingController(rootView: PanelView().environmentObject(model))

        if let button = item.button {
            button.target = self
            button.action = #selector(toggle(_:))
            button.setAccessibilityLabel("Vexa Geçit")
        }
        stateWatch = model.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in self?.setSymbol(state.menuSymbol) }
    }

    private func setSymbol(_ name: String) {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Vexa Geçit")
        image?.isTemplate = true
        item.button?.image = image
    }

    @objc private func toggle(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            show()
        }
    }

    func show() {
        guard let button = item.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Klavye (⌘Q, Esc) balona gitsin.
        popover.contentViewController?.view.window?.makeKey()
    }

    func close() {
        popover.performClose(nil)
    }
}

/// Ana pencereyi açar. SwiftUI'nin pencere açma eylemi ana pencere ilk göründüğünde saklanır;
/// balon SwiftUI sahnesinin dışında olduğu için bu eyleme buradan ulaşır.
@MainActor
enum MainWindow {
    static var openAction: OpenWindowAction?

    static func open(fallback: OpenWindowAction? = nil) {
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }), window.isVisible || window.isMiniaturized {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else if let action = openAction ?? fallback {
            action(id: "main")
        }
        NSApp.activate()
    }
}
