import SwiftUI

@main
struct SidebarApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if model.settings.finishedSetup { ConversationListView() } else { SetupView() }
            }
            .environment(model)
        }
    }
}
