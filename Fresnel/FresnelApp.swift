import SwiftUI

@main
struct FresnelApp: App {
    @State private var store = StatusStore()

    var body: some Scene {
        WindowGroup {
            BoardView()
                .environment(store)
        }
    }
}
