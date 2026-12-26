import SwiftUI

/// 設定。普段触らないPATだけをここに置く。
struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var showToken = false
    @State private var isTesting = false
    @State private var message = ""
    @State private var messageIsError = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceL) {
                    VStack(alignment: .leading, spacing: Theme.spaceS) {
                        SectionLabel(title: "GitHub PAT",
                                     detail: store.token.isEmpty ? "未設定" : "設定済み")
                        Card {
                            VStack(alignment: .leading, spacing: Theme.spaceM) {
                                HStack(spacing: Theme.spaceS) {
                                    Group {
                                        if showToken {
                                            TextField("Personal Access Token", text: $store.token)
                                        } else {
                                            SecureField("Personal Access Token", text: $store.token)
                                        }
                                    }
                                    .font(.subheadline.monospaced())
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .submitLabel(.done)
                                    // 入力したらそのまま接続テストまで進める
                                    .onSubmit {
                                        if !store.token.isEmpty && !isTesting {
                                            Task { await testConnection() }
                                        }
                                    }
                                    Button {
                                        showToken.toggle()
                                    } label: {
                                        Image(systemName: showToken ? "eye.slash" : "eye")
                                            .frame(minWidth: 44, minHeight: 44)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(showToken ? "PATを隠す" : "PATを表示")
                                    .accessibilityHint("GitHubの個人アクセストークンの表示を切り替えます")
                                }
                                Hairline()
                                Text("表示に切り替えると外部キーボードが使えます。PATはKeychainのみに保存され、api.github.com以外へ送られません。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                DisclosureGroup("必要な権限") {
                                    Text("Contents読み書き。workflowを置く場合はWorkflows読み書き、新規作成する場合はAdministration読み書き、ビルド確認にActions読み取り。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.caption.weight(.semibold))

                                Button {
                                    Task { await testConnection() }
                                } label: {
                                    HStack(spacing: Theme.spaceS) {
                                        if isTesting { ProgressView().controlSize(.small).accessibilityHidden(true) }
                                        Text(isTesting ? "確認中…" : "接続をテスト")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .primaryButton()
                                .disabled(store.token.isEmpty || isTesting)

                                if !message.isEmpty {
                                    NoticeRow(kind: messageIsError ? .failure : .success,
                                              text: message)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: Theme.spaceS) {
                        SectionLabel(title: "このアプリについて")
                        Card {
                            VStack(alignment: .leading, spacing: Theme.spaceM) {
                                Text("GHEditorは、GHアップローダ・出荷前検査・配布ソース生成を1つに合わせたものです。元のアプリとリポジトリはそのまま残っています。")
                                    .font(.subheadline)
                                InfoRow(label: "現在のリポジトリ",
                                        value: store.selectedRepo.isEmpty ? "未選択" : store.selectedRepo,
                                        mono: !store.selectedRepo.isEmpty)
                                InfoRow(label: "最近使った件数",
                                        value: "\(store.recentRepos.count)件")
                            }
                        }
                    }
                }
                .padding(Theme.spaceM)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.pageBackground)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func testConnection() async {
        isTesting = true
        defer { isTesting = false }
        do {
            let login = try await GitHubClient(token: store.token).currentUser()
            store.loginName = login
            message = "\(login) として認証されました。アップロードタブで使えます。"
            messageIsError = false
            if let repos = try? await GitHubClient(token: store.token).listMyRepos() {
                store.myRepos = repos
            }
        } catch {
            message = "接続できませんでした。PATの期限と権限を確認してください。(\(error.localizedDescription))"
            messageIsError = true
        }
    }
}
