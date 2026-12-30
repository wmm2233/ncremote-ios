import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let service: PlayerService
    let theme: Customization

    init() {
        let settings = AppSettings()
        let theme = Customization()
        self.settings = settings
        self.theme = theme
        self.service = PlayerService(settings: settings)
        WatchSyncManager.shared.start(settings: settings)
    }
}

@main
struct NCRemoteApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView(service: model.service, settings: model.settings, theme: model.theme)
        }
    }
}
