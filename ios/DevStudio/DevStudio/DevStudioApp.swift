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
    @State private var selectedTab = 1 // 起動時はビルドタブ

    var body: some View {
        TabView(selection: $selectedTab) {
            // 選択中だけ塗りアイコン。輪郭が既定、選択が塗り。
            UploadView(selectedTab: $selectedTab)
                .tabItem { Label("アップロード",
                                 systemImage: selectedTab == 0
                                     ? "arrow.up.circle.fill" : "arrow.up.circle") }
                .tag(0)
            BuildView(selectedTab: $selectedTab)
                .tabItem { Label("ビルド",
                                 systemImage: selectedTab == 1
                                     ? "hammer.fill" : "hammer") }
                .tag(1)
            InspectorView()
                .tabItem { Label("検査",
                                 systemImage: selectedTab == 2
                                     ? "checkmark.shield.fill" : "checkmark.shield") }
                .tag(2)
            SourceView()
                .tabItem { Label("ソース",
                                 systemImage: selectedTab == 3
                                     ? "list.bullet.rectangle.fill"
                                     : "list.bullet.rectangle") }
                .tag(3)
            SettingsView()
                .tabItem { Label("設定",
                                 systemImage: selectedTab == 4
                                     ? "gearshape.fill" : "gearshape") }
                .tag(4)
        }
    }
}
