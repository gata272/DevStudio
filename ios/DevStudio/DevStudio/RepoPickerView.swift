import SwiftUI

/// リポジトリ切替シート。検索付き一覧で、最近使ったものが先頭に来る。
/// 手入力と新規作成もここに置き、主画面へ戻らずに済ませる。
struct RepoPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var manualRepo = ""
    @State private var newRepoName = ""
    @State private var newRepoPrivate = false
    @State private var isLoading = false
    @State private var isCreating = false
    @State private var message = ""
    @State private var messageIsError = false
    @FocusState private var searchFocused: Bool

    private func matches(_ name: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    private var filteredRecent: [RepoInfo] {
        store.recentRepoInfos.filter { matches($0.fullName) }
    }

    private var filteredAll: [RepoInfo] {
        store.myRepos.filter { matches($0.fullName) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !filteredRecent.isEmpty {
                    Section("最近使ったリポジトリ（\(filteredRecent.count)件）") {
                        ForEach(filteredRecent) { repo in
                            repoRow(repo)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                store.removeRecent(filteredRecent[index].fullName)
                            }
                        }
                    }
                }

                Section {
                    if isLoading {
                        LoadingRow(text: "リポジトリ一覧を取得中…")
                    }
                    if filteredAll.isEmpty && !isLoading {
                        Text(store.token.isEmpty
                             ? "設定タブでPATを入れると、自分の一覧から選べます。下の手入力でも指定できます。"
                             : "該当するリポジトリがありません。検索語を変えるか、右上の更新を試してください。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filteredAll) { repo in
                        repoRow(repo)
                    }
                } header: {
                    Text("すべてのリポジトリ（\(filteredAll.count)件）")
                        .monospacedDigit()
                } footer: {
                    if !message.isEmpty {
                        Text(message)
                            .foregroundStyle(messageIsError ? Theme.danger : Color.secondary)
                    }
                }

                Section("手入力で指定") {
                    TextField("owner/repo（例: gata272/Temporary）", text: $manualRepo)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit {
                            let name = manualRepo.trimmingCharacters(in: .whitespaces)
                            if name.contains("/") {
                                store.select(repo: name)
                                dismiss()
                            }
                        }
                    Button("このリポジトリを使う") {
                        let name = manualRepo.trimmingCharacters(in: .whitespaces)
                        store.select(repo: name)
                        dismiss()
                    }
                    .disabled(!manualRepo.contains("/"))
                }

                Section("新しいリポジトリ") {
                    TextField("リポジトリ名（例: MyApp）", text: $newRepoName)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit {
                            if !store.token.isEmpty && !newRepoName.isEmpty && !isCreating {
                                Task { await createRepo() }
                            }
                        }
                    Toggle("Privateにする", isOn: $newRepoPrivate)
                    Button(isCreating ? "作成中…" : "この名前でリポジトリを作成") {
                        Task { await createRepo() }
                    }
                    .disabled(store.token.isEmpty || newRepoName.isEmpty || isCreating)
                    Text("作成にはPATのAdministration権限が必要です。作成するとそのまま選択されます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.pageBackground)
            .navigationTitle("リポジトリを選ぶ")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "リポジトリ名で検索")
            .modifier(SearchFocusModifier(focused: $searchFocused))
            // 開いたらすぐ打てる。最近使ったものは検索なしでも先頭にある
            .onAppear {
                if store.recentRepos.count > 3 { searchFocused = true }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Label("一覧を更新", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.token.isEmpty || isLoading)
                }
            }
            .task {
                if !store.token.isEmpty && store.myRepos.isEmpty {
                    await reload()
                }
            }
        }
    }

    private func repoRow(_ repo: RepoInfo) -> some View {
        Button {
            store.select(repo: repo.fullName)
            dismiss()
        } label: {
            HStack(spacing: Theme.spaceM) {
                IconTile(symbol: repo.isPrivate ? "lock" : "folder",
                         filled: repo.fullName == store.selectedRepo)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.fullName)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(repo.isPrivate
                         ? "Private、既定ブランチ \(repo.defaultBranch)"
                         : "既定ブランチ \(repo.defaultBranch)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if repo.fullName == store.selectedRepo {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .pressable()
        .accessibilityLabel("\(repo.fullName) を使う")
        .accessibilityValue(repo.isPrivate ? "Private、既定ブランチ \(repo.defaultBranch)" : "既定ブランチ \(repo.defaultBranch)")
        .accessibilityAddTraits(repo.fullName == store.selectedRepo ? .isSelected : [])
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            store.myRepos = try await GitHubClient(token: store.token).listMyRepos()
            message = store.myRepos.isEmpty
                ? "取得できるリポジトリがありませんでした。PATの対象範囲を確認してください。"
                : ""
            messageIsError = store.myRepos.isEmpty
        } catch {
            message = "一覧の取得に失敗しました。表示中は前回のキャッシュです。(\(error.localizedDescription))"
            messageIsError = true
        }
    }

    private func createRepo() async {
        isCreating = true
        defer { isCreating = false }
        do {
            let created = try await GitHubClient(token: store.token).createRepository(
                name: newRepoName.trimmingCharacters(in: .whitespaces),
                isPrivate: newRepoPrivate)
            let info = RepoInfo(fullName: created.fullName,
                                defaultBranch: created.defaultBranch,
                                isPrivate: newRepoPrivate)
            if !store.myRepos.contains(where: { $0.fullName == info.fullName }) {
                store.myRepos.insert(info, at: 0)
            }
            store.select(repo: created.fullName)
            dismiss()
        } catch {
            message = "作成できませんでした。名前の重複とPATのAdministration権限を確認してください。(\(error.localizedDescription))"
            messageIsError = true
        }
    }
}

/// searchFocused は iOS 18 以降のため、iOS 17 では何もしない。
private struct SearchFocusModifier: ViewModifier {
    var focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.searchFocused(focused)
        } else {
            content
        }
    }
}
