import SwiftUI

@main
struct DevStudioApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Theme.accent)
        }
    }
}

struct ContentView: View {
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            UploadView(selectedTab: $selectedTab)
                .tabItem { Label("アップロード", systemImage: "arrow.up.circle") }
                .tag(0)
            BuildView(selectedTab: $selectedTab)
                .tabItem { Label("ビルド", systemImage: "hammer") }
                .tag(1)
            InspectorView()
                .tabItem { Label("検査", systemImage: "checkmark.shield") }
                .tag(2)
            SourceView()
                .tabItem { Label("ソース", systemImage: "list.bullet.rectangle") }
                .tag(3)
            SettingsView()
                .tabItem { Label("設定", systemImage: "gearshape") }
                .tag(4)
        }
    }
}
