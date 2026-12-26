import SwiftUI

@main
struct HeadPlayApp: App {
    @State private var model = AppModel.live()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(.signal)
                .onOpenURL { model.spotify.handle($0) }
        }
        .onChange(of: phase, initial: true) { _, phase in
            switch phase {
            case .active: Task { await model.becameActive() }
            case .background: model.enteredBackground()
            default: break
            }
        }
    }
}
