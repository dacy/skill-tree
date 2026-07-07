import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        if store.data.profile.onboarded {
            TabView {
                TodayView()
                    .tabItem {
                        Label("Today", systemImage: "square.and.pencil")
                    }
                SkillGridView()
                    .tabItem {
                        Label("Skills", systemImage: "circle.hexagongrid.fill")
                    }
                ProfileView()
                    .tabItem {
                        Label("You", systemImage: "person.crop.circle")
                    }
            }
        } else {
            OnboardingView()
        }
    }
}

#Preview {
    RootView()
        .environment(AppStore())
}
