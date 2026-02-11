import SwiftUI

@main
struct RecallGuardApp: App {
    @StateObject private var model = RecallGuardViewModel.makeDefault()
    @State private var showMainWindow = true
    @State private var showSearchOverlay = false
    private let hotkeyManager = GlobalHotkeyManager()

    var body: some Scene {
        Window("RecallGuard", id: "main") {
            MainContentView(showSearchOverlay: $showSearchOverlay)
                .environmentObject(model)
                .frame(minWidth: 1100, minHeight: 720)
                .task {
                    await model.bootstrap()
                }
                .onAppear {
                    hotkeyManager.start {
                        showSearchOverlay = true
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                .onDisappear {
                    hotkeyManager.stop()
                }
        }

        MenuBarExtra {
            MenuBarPanel(showMainWindow: $showMainWindow, showSearchOverlay: $showSearchOverlay)
                .environmentObject(model)
        } label: {
            Label(menuLabelText, systemImage: menuIconName)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuIconName: String {
        switch model.captureState {
        case .off:
            return "circle"
        case .on:
            return "record.circle.fill"
        case .paused:
            return "pause.circle.fill"
        case .needsPermission:
            return "exclamationmark.triangle.fill"
        case .error:
            return "xmark.octagon.fill"
        case .locked:
            return "lock.circle.fill"
        }
    }

    private var menuLabelText: String {
        switch model.captureState {
        case .on:
            return "Logging ON"
        case .paused:
            return "Logging Paused"
        case .needsPermission:
            return "Needs Permission"
        case .error:
            return "Error"
        case .locked:
            return "Locked"
        case .off:
            return "RecallGuard"
        }
    }
}
