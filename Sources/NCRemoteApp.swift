import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let service: PlayerService

    init() {
        let settings = AppSettings()
        self.settings = settings
        self.service = PlayerService(settings: settings)
    }
}

@main
struct NCRemoteApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView(service: model.service, settings: model.settings)
        }
    }
}
