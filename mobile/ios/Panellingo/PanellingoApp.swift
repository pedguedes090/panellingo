import SwiftData
import SwiftUI

@main
struct PanellingoApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(AppStore.container)
    }
}
