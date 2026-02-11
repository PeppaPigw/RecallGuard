import AppKit
import Foundation

final class GlobalHotkeyManager {
    private var monitor: Any?

    func start(onTrigger: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { event in
            let flags = event.modifierFlags.intersection([.command, .shift])
            if flags == [.command, .shift], event.keyCode == 3 {
                Task { @MainActor in
                    onTrigger()
                }
            }
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    deinit {
        stop()
    }
}
