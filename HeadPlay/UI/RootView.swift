import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.hasOnboarded {
                NavigationStack { HomeView() }
            } else {
                OnboardingView()
            }
        }
        .background(.black)
        .animation(.smooth, value: model.hasOnboarded)
    }
}
