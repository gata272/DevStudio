import SwiftUI

/// アップロードタブ。ZIP選択→リポジトリ指定→アップロードまで。
/// ビルド確認はビルドタブに分け、アップロード後はそちらへ誘導する。
struct UploadView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selectedTab: Int

    @State private var showingZipPicker = false
    @State private var zipName = ""
    @State private var rawZip: Data? = nil
    @State private var extraction = ZipFiles.Extraction()
    // よく使う指定は記憶して、毎回の入力をなくす
    @AppStorage("upload.stripTopFolder") private var stripTopFolder = true
    @AppStorage("upload.commitMessage") private var commitMessage = "Upload via GHEditor"
    @State private var isBusy = false
    @State private var progressDone = 0
    @State private var progressTotal = 0
    @State private var statusText = ""
    @State private var statusIsError = false

    @State private var uploadedSHA = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceL) {
                    RepoHeaderView()
                    zipSection
                    uploadSection
                }
                .padding(Theme.spaceM)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.pageBackground)
            .navigationTitle("GHEditor")
            .navigationBarTitleDisplayMode(.inline)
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
                            IconTile(symbol: "doc.zipper")
                            Text(zipName.isEmpty ? "ZIPを選ぶ" : zipName)
                                .font(zipName.isEmpty
                                      ? .subheadline.weight(.semibold)
                                      : .subheadline.monospaced())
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
                    .pressable()
                    .accessibilityLabel(zipName.isEmpty ? "ZIPを選ぶ" : "選択中のZIP、\(zipName)")
                    .accessibilityHint("タップするとZIPを選び直せます")

                    if rawZip != nil {
                        Toggle("最上位フォルダを取り除く", isOn: $stripTopFolder)
                            .onChange(of: stripTopFolder) { _, _ in reExtract() }
                        Text(stripTopFolder
                             ? "ZIP直下の1フォルダを外して、中身をそのまま置きます。"
                             : "ZIPのフォルダ構成のまま置きます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if stripTopFolder, extraction.topFolder == ".github" {
                            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                                NoticeRow(kind: .warning,
                                          text: "このままだと .github が取り除かれ、workflowが置かれません。")
                                Button("取り除くのをやめる") { stripTopFolder = false }
                                    .font(.caption.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                        }

                        if !extraction.files.isEmpty {
                            Hairline()
                            ForEach(extraction.files.prefix(5), id: \.path) { file in
                                Text(file.path)
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(.secondary)
                            }
                            if extraction.files.count > 5 {
                                Text("ほか \(extraction.files.count - 5) 件")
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
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        TextField("コミットメッセージ", text: $commitMessage)
                            .accessibilityLabel("コミットメッセージ")
                            .font(.subheadline)
                            .textInputAutocapitalization(.never)
                            .submitLabel(.done)
                            .frame(minHeight: 44)
                        Hairline()
                            .accessibilityHidden(true)
                    }

                    Button {
                        Task { await upload() }
                    } label: {
                        HStack {
                            if isBusy { ProgressView().accessibilityHidden(true) }
                            Text(isBusy ? "送信中…" : "リポジトリへアップロード")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .primaryButton()
                    .disabled(isBusy || uploadDisabledReason != nil)

                    if let reason = uploadDisabledReason, !isBusy {
                        HStack(spacing: Theme.spaceS) {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            // 理由の場所へ1タップで直接行けるようにする
                            if store.token.isEmpty {
                                Button("設定を開く") { selectedTab = 4 }
                                    .font(.caption.weight(.semibold))
                                    .frame(minHeight: 44)
                            } else if extraction.files.isEmpty {
                                Button("ZIPを選ぶ") { showingZipPicker = true }
                                    .font(.caption.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                        }
                    }

                    if isBusy, progressTotal > 0 {
                        ProgressView("アップロードの進捗", value: Double(progressDone),
                                     total: Double(progressTotal))
                        Text("\(progressDone) / \(progressTotal) ファイルを送信中（\(Format.percent(progressTotal > 0 ? Double(progressDone) / Double(progressTotal) : 0))）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    if !statusText.isEmpty {
                        NoticeRow(kind: statusIsError ? .failure : .success,
                                  text: statusText)
                    }

                    if !uploadedSHA.isEmpty {
                        Button {
                            selectedTab = 1
                        } label: {
                            Label("ビルドタブで確認", systemImage: "hammer")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .primaryButton()
                    } else {
                        Button("ビルド履歴を見る") { selectedTab = 1 }
                            .frame(minHeight: 44)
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
            uploadedSHA = sha
            store.pendingBuildSHA = sha
            statusText = "コミット \(String(sha.prefix(7))) で \(extraction.files.count) ファイルを置きました。"
            statusIsError = false
        } catch {
            statusText = "アップロードできませんでした。PATの権限（Contents）とリポジトリ名を確かめて、もう一度試してください。(\(error.localizedDescription))"
            statusIsError = true
        }
    }

}
