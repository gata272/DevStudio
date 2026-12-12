import SwiftUI

/// 主画面。リポジトリ選択・ZIP・アップロード・ビルド・IPA取得までをここで完結させる。
/// GHUploaderの不満点（リポジトリ指定が閉じたセクションの中）への回答として、
/// 現在のリポジトリは最上部に常時表示し、最近使ったものは1タップで切り替えられる。
struct UploadView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selectedTab: Int

    @State private var showingRepoPicker = false
    @State private var showingZipPicker = false
    @State private var zipName = ""
    @State private var rawZip: Data? = nil
    @State private var extraction = ZipFiles.Extraction()
    @State private var stripTopFolder = true
    @State private var commitMessage = "Upload via GHEditor"
    @State private var isBusy = false
    @State private var progressDone = 0
    @State private var progressTotal = 0
    @State private var statusText = ""
    @State private var statusIsError = false

    @State private var watchTask: Task<Void, Never>? = nil
    @State private var isWatching = false
    @State private var runStatus = ""
    @State private var runFailed = false
    @State private var runURL = ""
    @State private var artifactList: [ArtifactInfo] = []
    @State private var ipaURL: URL? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceL) {
                    repoSection
                    zipSection
                    uploadSection
                    buildSection
                }
                .padding(Theme.spaceM)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.pageBackground)
            .navigationTitle("GHEditor")
            .sheet(isPresented: $showingRepoPicker) {
                RepoPickerView()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showingZipPicker) {
                DocumentPicker { url in handlePickedZip(url) }
            }
            .task {
                // 起動時に一覧を静かに更新する（失敗してもキャッシュで使える）
                if !store.token.isEmpty {
                    if let repos = try? await GitHubClient(token: store.token).listMyRepos() {
                        store.myRepos = repos
                    }
                }
            }
        }
    }

    // MARK: - リポジトリ（常時表示）

    private var repoSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    Button {
                        showingRepoPicker = true
                    } label: {
                        HStack(spacing: Theme.spaceM) {
                            Image(systemName: "folder")
                                .font(.title3)
                                .foregroundStyle(Theme.accent)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.selectedRepo.isEmpty
                                     ? "リポジトリを選ぶ" : store.selectedRepo)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(store.selectedRepo.isEmpty
                                     ? "アップロード先を決めてください"
                                     : "タップして切り替え")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.selectedRepo.isEmpty
                                        ? "リポジトリを選ぶ"
                                        : "現在のリポジトリ \(store.selectedRepo)。タップして切り替え")

                    Divider()

                    HStack(spacing: Theme.spaceM) {
                        Text("ブランチ")
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("main", text: $store.branch)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(maxWidth: 180)
                    }
                    .font(.subheadline)
                }
            }

            if !store.recentRepos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.spaceS) {
                        ForEach(store.recentRepos, id: \.self) { name in
                            recentChip(name)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func recentChip(_ name: String) -> some View {
        let isSelected = name == store.selectedRepo
        return Button {
            store.select(repo: name)
        } label: {
            Text(name.split(separator: "/").last.map(String.init) ?? name)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, Theme.spaceM)
                .frame(minHeight: 44)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(isSelected ? Theme.accent : Theme.cardBackground,
                            in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: isSelected ? 0 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) に切り替え")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - ZIP

    private var zipSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "ZIPファイル",
                         detail: extraction.files.isEmpty
                             ? nil
                             : "\(extraction.files.count)ファイル \(Format.bytes(extraction.totalSize))")
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    Button {
                        showingZipPicker = true
                    } label: {
                        HStack(spacing: Theme.spaceM) {
                            Image(systemName: "doc.zipper")
                                .foregroundStyle(Theme.accent)
                                .accessibilityHidden(true)
                            Text(zipName.isEmpty ? "ZIPを選ぶ" : zipName)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(zipName.isEmpty ? "" : "選び直す")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if rawZip != nil {
                        Toggle("最上位フォルダを取り除く", isOn: $stripTopFolder)
                            .onChange(of: stripTopFolder) { _, _ in reExtract() }
                        Text(stripTopFolder
                             ? "ZIP直下の1フォルダを外して、中身をそのまま置きます。"
                             : "ZIPのフォルダ構成のまま置きます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if stripTopFolder, extraction.topFolder == ".github" {
                            HStack(alignment: .top, spacing: Theme.spaceS) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Theme.accent)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("このままだと .github が取り除かれ、workflowが置かれません。")
                                        .font(.caption)
                                    Button("取り除くのをやめる") { stripTopFolder = false }
                                        .font(.caption.weight(.semibold))
                                }
                            }
                        }

                        if !extraction.files.isEmpty {
                            Divider()
                            ForEach(extraction.files.prefix(8), id: \.path) { file in
                                Text(file.path)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(.secondary)
                            }
                            if extraction.files.count > 8 {
                                Text("ほか \(extraction.files.count - 8) 件")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - アップロード

    private var uploadDisabledReason: String? {
        if store.token.isEmpty { return "設定タブでPATを入れるとアップロードできます。" }
        if store.parsedRepo == nil { return "先にリポジトリを選んでください。" }
        if extraction.files.isEmpty { return "ZIPを選ぶとアップロードできます。" }
        return nil
    }

    private var uploadSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "アップロード")
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    TextField("コミットメッセージ", text: $commitMessage)
                        .textInputAutocapitalization(.never)
                        .frame(minHeight: 44)

                    Button {
                        Task { await upload() }
                    } label: {
                        HStack {
                            if isBusy { ProgressView() }
                            Text(isBusy ? "送信中…" : "リポジトリへアップロード")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .primaryButton()
                    .disabled(isBusy || uploadDisabledReason != nil)

                    if let reason = uploadDisabledReason, !isBusy {
                        HStack(spacing: Theme.spaceS) {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if store.token.isEmpty {
                                Button("設定を開く") { selectedTab = 3 }
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }

                    if isBusy, progressTotal > 0 {
                        ProgressView(value: Double(progressDone),
                                     total: Double(progressTotal))
                        Text("\(progressDone) / \(progressTotal) ファイルを送信中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    if !statusText.isEmpty {
                        HStack(alignment: .top, spacing: Theme.spaceS) {
                            Image(systemName: statusIsError
                                  ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(statusIsError ? Theme.accent : Color.secondary)
                                .accessibilityHidden(true)
                            Text(statusText)
                                .font(.subheadline)
                        }
                    }
                }
            }
        }
    }

    // MARK: - ビルドとIPA

    private var buildSection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "ビルドとIPA")
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    if runStatus.isEmpty {
                        Text("アップロードすると自動で見守ります。今の状況だけ知りたいときは下のボタンで確認できます。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        HStack(alignment: .top, spacing: Theme.spaceS) {
                            if isWatching { ProgressView() }
                            Text(runStatus)
                                .font(.subheadline)
                                .foregroundStyle(runFailed ? Theme.accent : Color.primary)
                        }
                    }

                    HStack(spacing: Theme.spaceM) {
                        Button(isWatching ? "監視を止める" : "ビルド状況を確認") {
                            if isWatching {
                                watchTask?.cancel()
                                isWatching = false
                                runStatus = "監視を止めました。もう一度確認できます。"
                            } else {
                                startWatch(matchSHA: nil)
                            }
                        }
                        .frame(minHeight: 44)
                        .disabled(store.token.isEmpty || store.parsedRepo == nil)

                        if !runURL.isEmpty, let url = URL(string: runURL) {
                            Link("GitHubで開く", destination: url)
                                .frame(minHeight: 44)
                        }
                    }

                    ForEach(artifactList) { artifact in
                        Button {
                            Task { await fetchArtifact(artifact) }
                        } label: {
                            Label("\(artifact.name) を取得（\(Format.bytes(artifact.size))）",
                                  systemImage: "arrow.down.circle")
                                .frame(minHeight: 44)
                        }
                        .disabled(isBusy)
                    }

                    if let ipaURL {
                        ShareLink(item: ipaURL) {
                            Label("IPAを共有（LiveContainerへ送る）",
                                  systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }
                        .primaryButton()
                    }
                }
            }
        }
    }

    // MARK: - 処理

    private func handlePickedZip(_ url: URL) {
        do {
            rawZip = try Data(contentsOf: url)
            zipName = url.lastPathComponent
            reExtract()
        } catch {
            statusText = "ZIPの読み込みに失敗しました。ファイルアプリで開けるZIPか確かめて、もう一度選んでください。(\(error.localizedDescription))"
            statusIsError = true
        }
    }

    private func reExtract() {
        guard let rawZip else { return }
        do {
            extraction = try ZipFiles.extract(data: rawZip, stripTopFolder: stripTopFolder)
            if extraction.files.isEmpty {
                statusText = "ZIPの中にファイルが見つかりませんでした。別のZIPを選んでください。"
                statusIsError = true
            } else {
                statusText = ""
                statusIsError = false
            }
        } catch {
            extraction = ZipFiles.Extraction()
            statusText = "ZIPの展開に失敗しました。ZIP形式か確かめて、もう一度選んでください。(\(error.localizedDescription))"
            statusIsError = true
        }
    }

    private func upload() async {
        guard let target = store.parsedRepo else { return }
        isBusy = true
        statusText = ""
        progressDone = 0
        progressTotal = extraction.files.count
        defer { isBusy = false }
        do {
            let sha = try await GitHubClient(token: store.token).uploadFiles(
                owner: target.owner, repo: target.repo,
                branch: store.branch.isEmpty ? "main" : store.branch,
                files: extraction.files,
                message: commitMessage.isEmpty ? "Upload via GHEditor" : commitMessage,
                progress: { done, _ in
                    Task { @MainActor in progressDone = done }
                })
            store.touchRecent(store.selectedRepo)
            statusText = "コミット \(String(sha.prefix(7))) で \(extraction.files.count) ファイルを置きました。ビルドを見守ります。"
            statusIsError = false
            startWatch(matchSHA: sha)
        } catch {
            statusText = "アップロードできませんでした。PATの権限（Contents）とリポジトリ名を確かめて、もう一度試してください。(\(error.localizedDescription))"
            statusIsError = true
        }
    }

    private func startWatch(matchSHA: String?) {
        guard store.parsedRepo != nil else { return }
        watchTask?.cancel()
        artifactList = []
        ipaURL = nil
        runFailed = false
        runStatus = matchSHA == nil ? "ビルド状況を取得中…" : "ビルドの開始を待っています…"
        isWatching = true
        watchTask = Task { await pollRuns(matchSHA: matchSHA) }
    }

    private func pollRuns(matchSHA: String?) async {
        guard let target = store.parsedRepo else { isWatching = false; return }
        let client = GitHubClient(token: store.token)
        let branch = store.branch.isEmpty ? "main" : store.branch
        for _ in 0..<40 {
            if Task.isCancelled { return }
            do {
                let runs = try await client.recentRuns(owner: target.owner,
                                                       repo: target.repo, branch: branch)
                // Pagesのデプロイはビルドではないので除く
                let builds = runs.filter { $0.name != "pages build and deployment" }
                let run = matchSHA != nil
                    ? builds.first(where: { $0.headSHA == matchSHA })
                    : builds.first
                if let run {
                    runURL = run.htmlURL
                    if run.status == "completed" {
                        if run.conclusion == "success" {
                            artifactList = (try? await client.listArtifacts(
                                owner: target.owner, repo: target.repo, runId: run.id)) ?? []
                            runStatus = artifactList.isEmpty
                                ? "ビルド成功（成果物はありません）"
                                : "ビルド成功。成果物を取得できます。"
                        } else {
                            runStatus = "ビルド終了: \(run.conclusion ?? "不明")。GitHubでログを確認してください。"
                            runFailed = true
                        }
                        isWatching = false
                        return
                    }
                    runStatus = "ビルド中…（\(run.status)）自動で更新します。"
                } else if matchSHA == nil {
                    runStatus = "まだビルドが始まっていません。"
                    isWatching = false
                    return
                }
            } catch {
                runStatus = "状況の取得に失敗しました。通信とPATを確かめて、もう一度確認してください。(\(error.localizedDescription))"
                runFailed = true
                isWatching = false
                return
            }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
        }
        runStatus = "監視を終了しました。終わっていない場合は、もう一度確認してください。"
        isWatching = false
    }

    private func fetchArtifact(_ artifact: ArtifactInfo) async {
        guard let target = store.parsedRepo else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let data = try await GitHubClient(token: store.token).downloadArtifact(
                owner: target.owner, repo: target.repo, artifactId: artifact.id)
            ipaURL = try ZipFiles.extractFirstIPA(data: data)
            statusText = "IPAを取得しました。下の「IPAを共有」からLiveContainerへ送ってください。"
            statusIsError = false
        } catch {
            statusText = "IPAの取得に失敗しました。もう一度試してください。(\(error.localizedDescription))"
            statusIsError = true
        }
    }
}
