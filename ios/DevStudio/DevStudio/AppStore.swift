import Foundation
import SwiftUI

/// リポジトリ1件。GitHub APIの /user/repos から作る。
struct RepoInfo: Identifiable, Codable, Equatable {
    var id: String { fullName }
    let fullName: String        // owner/repo
    let defaultBranch: String
    let isPrivate: Bool
}

/// アプリ全体で共有する状態。
/// 普段使う「今のリポジトリ」はここに置き、アップロード画面の最上部に常時出す。
/// 選択と最近使った一覧は端末に残し、次回起動でも同じ場所から始める。
@MainActor
final class AppStore: ObservableObject {
    @Published var token: String {
        didSet { TokenStore.save(token) }
    }
    @Published var selectedRepo: String {
        didSet { defaults.set(selectedRepo, forKey: Keys.selectedRepo) }
    }
    @Published var branch: String {
        didSet { defaults.set(branch, forKey: Keys.branch) }
    }
    @Published var recentRepos: [String] {
        didSet { defaults.set(recentRepos, forKey: Keys.recentRepos) }
    }
    @Published var myRepos: [RepoInfo] {
        didSet {
            if let data = try? JSONEncoder().encode(myRepos) {
                defaults.set(data, forKey: Keys.myRepos)
            }
        }
    }
    @Published var loginName: String = ""
    /// アップロード直後のコミット。ビルドタブが該当ランを開くために使う。
    @Published var pendingBuildSHA: String? = nil

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let selectedRepo = "devstudio.selectedRepo"
        static let branch = "devstudio.branch"
        static let recentRepos = "devstudio.recentRepos"
        static let myRepos = "devstudio.myRepos"
    }

    init() {
        token = TokenStore.load()
        selectedRepo = defaults.string(forKey: Keys.selectedRepo) ?? ""
        branch = defaults.string(forKey: Keys.branch) ?? "main"
        recentRepos = defaults.stringArray(forKey: Keys.recentRepos) ?? []
        if let data = defaults.data(forKey: Keys.myRepos),
           let repos = try? JSONDecoder().decode([RepoInfo].self, from: data) {
            myRepos = repos
        } else {
            myRepos = []
        }
    }

    var parsedRepo: (owner: String, repo: String)? {
        let parts = selectedRepo.split(separator: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    /// リポジトリを切り替える。既知なら既定ブランチも合わせ、最近使った先頭へ。
    func select(repo fullName: String) {
        selectedRepo = fullName
        if let known = myRepos.first(where: { $0.fullName == fullName }) {
            branch = known.defaultBranch
        }
        touchRecent(fullName)
    }

    func touchRecent(_ fullName: String) {
        guard !fullName.isEmpty else { return }
        var list = recentRepos.filter { $0 != fullName }
        list.insert(fullName, at: 0)
        recentRepos = Array(list.prefix(8))
    }

    func removeRecent(_ fullName: String) {
        recentRepos = recentRepos.filter { $0 != fullName }
    }

    /// 最近使った順に並べたリポジトリ（既知情報があれば付ける）。
    var recentRepoInfos: [RepoInfo] {
        recentRepos.map { name in
            myRepos.first(where: { $0.fullName == name })
                ?? RepoInfo(fullName: name, defaultBranch: "main", isPrivate: false)
        }
    }
}
