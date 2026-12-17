import SwiftUI

@main
struct ReadsApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = ReadsStore()

    init() {
        BackgroundRefreshManager.register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .task {
                    await store.refreshIfNeededOnForeground()
                }
                .onChange(of: scenePhase) { newPhase in
                    switch newPhase {
                    case .active:
                        Task {
                            await store.refreshIfNeededOnForeground()
                        }
                    case .background:
                        BackgroundRefreshManager.schedule()
                    case .inactive:
                        break
                    @unknown default:
                        break
                    }
                }
        }
    }
}
