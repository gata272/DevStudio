import SwiftUI
import UIKit

// MARK: - モデル

struct SourceRepoEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var enabled = true
    var repo: String
    var name: String
    var bundleId: String
    var description: String = ""
    var category: String = "utilities"
    var privacy: String = ""
    var entitlements: String = ""
    var iconURL: String = ""
    var subtitle: String = ""
}

struct SourceSettings: Codable, Equatable {
    var sourceName = "たの自作アプリ"
    var sourceId = "com.example.gata272.source"
    var owner = "gata272"
    var sourceURL = "https://gata272.github.io/Temporary5/apps.json"
    var sourceDescription = "自作IPAの配布ソース。GitHub Actionsでビルドした未署名IPAを公開しています。"
    var repos: [SourceRepoEntry] = SourceSettings.defaultRepos

    static let defaultRepos: [SourceRepoEntry] = [
        .init(repo: "DevStudio", name: "GHEditor", bundleId: "com.example.devstudio",
              description: "ZIPアップロード、出荷前検査、配布ソース生成を1つに合わせた開発用アプリ。",
              category: "developer"),
        .init(repo: "Temporary", name: "出荷前検査", bundleId: "com.example.inspector",
              description: "IPAやプロジェクトZIPの拡張混入・アイコン・scheme不一致・秘密情報を検査するアプリ。",
              category: "developer"),
        .init(repo: "Temporary2", name: "長文マイニング", bundleId: "com.example.passagemining",
              description: "英文の未知語をタップして、正誤トレーナー用カードを書き出すアプリ。"),
        .init(repo: "Temporary3", name: "聴取考古学", bundleId: "com.example.listeningarchaeology",
              description: "Spotify再生履歴から、あの日の再生や埋もれた名曲を掘り起こすアプリ。",
              category: "entertainment"),
        .init(repo: "Temporary4", name: "ガチャ履歴メモ", bundleId: "com.example.gachamemo",
              description: "原神・スターレイル・ゼンゼロのガチャ記録と天井カウンタのメモ。"),
        .init(repo: "Temporary6", name: "全曲制覇率", bundleId: "com.example.discographycompletion",
              description: "好きなアーティストのカタログのうち何曲聴いたかと未聴曲の一覧。",
              category: "entertainment"),
        .init(repo: "GlassRain", name: "ガラスの雨", bundleId: "com.example.glassrain",
              description: "再生中の曲とマイクのビートで水面に波紋が広がるビジュアライザ。",
              category: "entertainment", privacy: "NSMicrophoneUsageDescription="),
        .init(repo: "Phone-Clone", name: "電話", bundleId: "com.example.phoneclone",
              description: "標準の電話アプリ風UIの記録アプリ。"),
    ]
}

// MARK: - 生成ロジック（Web版 Temporary5 の移植）
// 仕様: AltStore公式 https://faq.altstore.io/developers/make-a-source
// marketplaceIDは公証アプリ専用なので入れない（SideStoreが誤認する）。

enum SourceBuilder {
    static func versionFromTag(_ tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        if let range = trimmed.range(of: #"^v?(\d+(?:\.\d+){0,3})(?:[-+].*)?$"#, options: .regularExpression) {
            _ = range
            var core = trimmed
            if core.hasPrefix("v") || core.hasPrefix("V") { core.removeFirst() }
            let cut = core.firstIndex(where: { $0 == "-" || $0 == "+" }) ?? core.endIndex
            return String(core[..<cut])
        }
        var fallback = trimmed
        if fallback.hasPrefix("v") || fallback.hasPrefix("V") { fallback.removeFirst() }
        return fallback
    }

    /// Release配列 → versions配列（新しい順を維持。順序が最新判定に使われる）
    static func versions(fromReleases releases: [[String: Any]], maxVersions: Int = 5) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for release in releases where out.count < maxVersions {
            if release["draft"] as? Bool == true { continue }
            let assets = release["assets"] as? [[String: Any]] ?? []
            let ipas = assets.filter {
                ($0["name"] as? String)?.lowercased().hasSuffix(".ipa") == true
                    && ($0["browser_download_url"] as? String) != nil
            }
            guard let asset = ipas.max(by: {
                ($0["size"] as? Int ?? 0) < ($1["size"] as? Int ?? 0)
            }) else { continue }
            var version: [String: Any] = [
                "version": versionFromTag(release["tag_name"] as? String ?? ""),
                "date": String(((release["published_at"] as? String)
                                ?? (release["created_at"] as? String) ?? "").prefix(10)),
                "downloadURL": asset["browser_download_url"] as? String ?? "",
                "size": asset["size"] as? Int ?? 0,
            ]
            let notes = (release["body"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty {
                version["localizedDescription"] = String(notes.prefix(2000))
            }
            out.append(version)
        }
        return out
    }

    static func parsePrivacy(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty && !value.isEmpty { out[key] = value }
        }
        return out
    }

    static func parseList(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func buildSource(settings: SourceSettings,
                            versionsByEntry: [UUID: [[String: Any]]]) -> [String: Any] {
        let apps: [[String: Any]] = settings.repos.compactMap { entry in
            guard let versions = versionsByEntry[entry.id], !versions.isEmpty else { return nil }
            var app: [String: Any] = [
                "name": entry.name.isEmpty ? entry.repo : entry.name,
                "bundleIdentifier": entry.bundleId,
                "developerName": settings.owner,
                "localizedDescription": entry.description,
                "iconURL": entry.iconURL.isEmpty
                    ? (settings.owner.isEmpty ? "" : "https://github.com/\(settings.owner).png")
                    : entry.iconURL,
                "tintColor": "#C73E1D",
                "category": entry.category.isEmpty ? "utilities" : entry.category,
                "versions": versions,
                "appPermissions": [
                    "entitlements": parseList(entry.entitlements),
                    "privacy": parsePrivacy(entry.privacy),
                ] as [String: Any],
            ]
            if !entry.subtitle.isEmpty { app["subtitle"] = entry.subtitle }
            return app
        }
        var source: [String: Any] = [
            "name": settings.sourceName.isEmpty ? "My Apps" : settings.sourceName,
            "identifier": settings.sourceId,
            "subtitle": "自作アプリの配布ソース",
            "description": settings.sourceDescription,
            "iconURL": settings.owner.isEmpty ? "" : "https://github.com/\(settings.owner).png",
            "website": settings.sourceURL,
            "tintColor": "#C73E1D",
            "featuredApps": apps.prefix(5).compactMap { $0["bundleIdentifier"] as? String },
            "apps": apps,
            "news": [] as [Any],
        ]
        if !settings.sourceURL.isEmpty { source["sourceURL"] = settings.sourceURL }
        return source
    }

    /// 公式仕様の必須キー検証。問題点の配列を返す（空なら合格）。
    static func validate(_ source: [String: Any]) -> [String] {
        var problems: [String] = []
        if (source["name"] as? String ?? "").isEmpty { problems.append("source.name がありません") }
        if source["marketplaceID"] != nil {
            problems.append("marketplaceID は公証アプリ専用です。入れるとSideStoreが誤認します")
        }
        let apps = source["apps"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        for (i, app) in apps.enumerated() {
            let label = "apps[\(i)]" + ((app["name"] as? String).map { "(\($0))" } ?? "")
            if (app["name"] as? String ?? "").isEmpty { problems.append("\(label): name がありません") }
            let bundleId = app["bundleIdentifier"] as? String ?? ""
            if bundleId.isEmpty {
                problems.append("\(label): bundleIdentifier がありません（アプリ欄のbundle IDを入力）")
            } else if seen.contains(bundleId) {
                problems.append("\(label): bundleIdentifier が重複しています")
            } else {
                seen.insert(bundleId)
            }
            if (app["developerName"] as? String ?? "").isEmpty {
                problems.append("\(label): developerName がありません（GitHubユーザー名を入力）")
            }
            if app["localizedDescription"] == nil {
                problems.append("\(label): localizedDescription がありません")
            }
            if (app["iconURL"] as? String ?? "").isEmpty {
                problems.append("\(label): iconURL がありません（アイコンURLかGitHubユーザー名を入力）")
            }
            if app["marketplaceID"] != nil {
                problems.append("\(label): marketplaceID は入れないでください")
            }
            let permissions = app["appPermissions"] as? [String: Any]
            if permissions?["entitlements"] as? [Any] == nil
                || permissions?["privacy"] as? [String: Any] == nil {
                problems.append("\(label): appPermissions (entitlements配列/privacy辞書) が必要です")
            }
            let versions = app["versions"] as? [[String: Any]] ?? []
            if versions.isEmpty {
                problems.append("\(label): versions が空です")
            }
            for (j, version) in versions.enumerated() {
                let vlabel = "\(label).versions[\(j)]"
                if (version["version"] as? String ?? "").isEmpty {
                    problems.append("\(vlabel): version がありません")
                }
                let date = version["date"] as? String ?? ""
                if date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil {
                    problems.append("\(vlabel): date がISO 8601ではありません")
                }
                let url = version["downloadURL"] as? String ?? ""
                if !url.hasPrefix("https://") {
                    problems.append("\(vlabel): downloadURL がhttpsではありません")
                }
                if (version["size"] as? Int ?? 0) <= 0 {
                    problems.append("\(vlabel): size (バイト数) が必要です")
                }
            }
        }
        if apps.isEmpty { problems.append("アプリが1つも入っていません") }
        return problems
    }
}

// MARK: - 画面

struct SourceView: View {
    @EnvironmentObject private var store: AppStore

    @State private var settings: SourceSettings =
        DocStore.load(SourceSettings.self, from: "source-settings.json") ?? SourceSettings()
    @State private var statuses: [UUID: String] = [:]
    @State private var isGenerating = false
    @State private var generatedJSON = ""
    @State private var problems: [String] = []
    @State private var shareURL: URL? = nil
    @State private var copied = false
    @State private var lastDeleted: (entry: SourceRepoEntry, index: Int)? = nil

    private let categories = ["utilities", "developer", "entertainment",
                              "productivity", "education", "games", "other"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceL) {
                    sourceInfoSection
                    appsSection
                    generateSection
                }
                .padding(Theme.spaceM)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.pageBackground)
            // 生成は最下部に常時置く。アプリ一覧を最後までスクロールしなくてよい
            .safeAreaInset(edge: .bottom) { generateBar }
            .navigationTitle("配布ソース")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: settings) { _, newValue in
                DocStore.save(newValue, to: "source-settings.json")
            }
        }
    }

    private var sourceInfoSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "ソース情報")
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    field("ソース名", text: $settings.sourceName)
                    field("GitHubユーザー名", text: $settings.owner, mono: true)
                    field("公開するapps.jsonのURL", text: $settings.sourceURL, mono: true)
                    field("ソースID", text: $settings.sourceId, mono: true)
                    Text("生成したapps.jsonを公開URLの場所（例: Temporary5リポジトリのルート）に置くと、SideStore・LiveContainer・AltStoreで購読できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "載せるアプリ",
                         detail: "\(settings.repos.filter(\.enabled).count)件有効")
            ForEach($settings.repos) { $entry in
                Card {
                    VStack(alignment: .leading, spacing: Theme.spaceM) {
                        HStack(spacing: Theme.spaceM) {
                            Toggle(entry.name.isEmpty ? entry.repo : entry.name,
                                   isOn: $entry.enabled)
                                .font(.subheadline.weight(.semibold))
                            Button(role: .destructive) {
                                deleteEntry(entry)
                            } label: {
                                Image(systemName: "trash")
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("\(entry.name)を一覧から削除")
                            .accessibilityHint("配布ソースの生成対象から外します")
                        }
                        if entry.enabled {
                            field("アプリ名", text: $entry.name)
                            field("リポジトリ名", text: $entry.repo, mono: true)
                            field("bundle ID", text: $entry.bundleId, mono: true)
                            field("説明", text: $entry.description)
                            HStack {
                                Text("カテゴリ").foregroundStyle(.secondary)
                                Spacer()
                                Picker("カテゴリ", selection: $entry.category) {
                                    ForEach(categories, id: \.self) { Text($0).tag($0) }
                                }
                                .pickerStyle(.menu)
                            }
                            .font(.subheadline)
                            field("権限申告（例: NSMicrophoneUsageDescription=マイクでビートを検出）",
                                  text: $entry.privacy, mono: true)
                            if let status = statuses[entry.id] {
                                NoticeRow(kind: .info, text: status)
                            }
                        }
                    }
                }
            }
            Button {
                settings.repos.append(SourceRepoEntry(repo: "", name: "", bundleId: ""))
            } label: {
                Label("アプリを追加", systemImage: "plus.circle")
                    .frame(minHeight: 44)
            }
            if let deleted = lastDeleted {
                HStack(spacing: Theme.spaceM) {
                    Text("「\(deleted.entry.name)」を削除しました")
                        .font(.subheadline)
                    Button("元に戻す") {
                        settings.repos.insert(deleted.entry,
                                              at: min(deleted.index, settings.repos.count))
                        lastDeleted = nil
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                }
            }
            Text("権限の申告はIPAの中身と照合され、食い違うとインストールを拒否されます。マイク・カメラ・写真などを使うアプリは申告を書いてください。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 画面下に浮く生成ボタン（素材は浮遊部品だけに使う）。
    private var generateBar: some View {
        Button {
            Task { await generate() }
        } label: {
            HStack(spacing: Theme.spaceS) {
                if isGenerating { ProgressView().accessibilityHidden(true) }
                Text(isGenerating ? "Releaseを取得中…" : "取得してapps.jsonを生成")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .primaryButton()
        .disabled(isGenerating || settings.owner.isEmpty)
        .padding(.horizontal, Theme.spaceM)
        .padding(.vertical, Theme.spaceS)
        .background(.regularMaterial)
    }

    private var generateSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "生成結果")
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    if settings.owner.isEmpty {
                        Text("GitHubユーザー名を入れると生成できます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !problems.isEmpty {
                        NoticeRow(kind: .failure,
                                  text: "直すところが \(problems.count) 件あります")
                        ForEach(problems, id: \.self) { problem in
                            Text(problem)
                                .font(.caption)
                                .padding(.leading, Theme.spaceM)
                        }
                    } else if !generatedJSON.isEmpty {
                        NoticeRow(kind: .success,
                                  text: "検証を通りました。apps.jsonを公開場所に置き換えてください。")
                    } else if settings.owner.isEmpty == false {
                        Text("下のボタンで生成すると、結果がここに出ます。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if !generatedJSON.isEmpty {
                        HStack(spacing: Theme.spaceM) {
                            Button(copied ? "コピーしました" : "apps.jsonをコピー") {
                                UIPasteboard.general.string = generatedJSON
                                copied = true
                                Task {
                                    try? await Task.sleep(for: .seconds(2))
                                    copied = false
                                }
                            }
                            .frame(minHeight: 44)
                            if let shareURL {
                                ShareLink(item: shareURL) {
                                    Text("apps.jsonを共有")
                                        .frame(minHeight: 44)
                                }
                            }
                        }
                        if let side = addURL(scheme: "sidestore"),
                           let alt = addURL(scheme: "altstore") {
                            HStack(spacing: Theme.spaceM) {
                                Link("ソースをSideStoreに追加", destination: side)
                                    .frame(minHeight: 44)
                                Link("AltStoreに追加", destination: alt)
                                    .frame(minHeight: 44)
                            }
                            .font(.subheadline)
                        }
                        DisclosureGroup("apps.jsonを見る") {
                            Text(generatedJSON)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(Theme.spaceS)
                                .background(Theme.insetBackground,
                                            in: RoundedRectangle(cornerRadius: Theme.radiusSmall,
                                                                 style: .continuous))
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, mono: Bool = false) -> some View {
        LabeledField(label: label, text: text, mono: mono)
    }

    private func deleteEntry(_ entry: SourceRepoEntry) {
        guard let index = settings.repos.firstIndex(where: { $0.id == entry.id }) else { return }
        lastDeleted = (settings.repos[index], index)
        settings.repos.remove(at: index)
    }

    private func addURL(scheme: String) -> URL? {
        guard !settings.sourceURL.isEmpty else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = settings.sourceURL.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return URL(string: "\(scheme)://source?url=\(encoded)")
    }

    private func generate() async {
        isGenerating = true
        defer { isGenerating = false }
        let client = GitHubClient(token: store.token)
        var versionsByEntry: [UUID: [[String: Any]]] = [:]
        for entry in settings.repos where entry.enabled {
            let parts = entry.repo.split(separator: "/")
            let owner = parts.count == 2 ? String(parts[0]) : settings.owner
            let repo = parts.count == 2 ? String(parts[1]) : entry.repo
            do {
                let releases = try await client.listReleases(owner: owner, repo: repo)
                let versions = SourceBuilder.versions(fromReleases: releases)
                if versions.isEmpty {
                    statuses[entry.id] = "IPA付きReleaseがありません。タグを打ってReleaseにIPAを添付してください。"
                } else {
                    versionsByEntry[entry.id] = versions
                    let latest = versions[0]
                    let size = Format.bytes(latest["size"] as? Int ?? 0)
                    statuses[entry.id] = "最新 \(latest["version"] as? String ?? "")（\(latest["date"] as? String ?? "")、\(size)）／全\(versions.count)版"
                }
            } catch {
                statuses[entry.id] = "取得できませんでした。リポジトリ名を確かめてください。(\(error.localizedDescription))"
            }
        }
        let source = SourceBuilder.buildSource(settings: settings,
                                               versionsByEntry: versionsByEntry)
        problems = SourceBuilder.validate(source)
        if let data = try? JSONSerialization.data(
            withJSONObject: source, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            generatedJSON = text
            shareURL = DocStore.tempFile(name: "apps.json", data: data)
        }
    }
}
