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
                                    if showToken {
                                        TextField("Personal Access Token", text: $store.token)
                                            .textInputAutocapitalization(.never)
                                            .autocorrectionDisabled()
                                    } else {
                                        SecureField("Personal Access Token", text: $store.token)
                                            .textInputAutocapitalization(.never)
                                            .autocorrectionDisabled()
                                    }
                                    Button {
                                        showToken.toggle()
                                    } label: {
                                        Image(systemName: showToken ? "eye.slash" : "eye")
                                            .frame(minWidth: 44, minHeight: 44)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(showToken ? "PATを隠す" : "PATを表示")
                                }
                                Text("目のアイコンで表示に切り替えると、Simejiなど全てのキーボードが使えます（パスワード欄ではiOSの仕様で外部キーボードが無効になります）。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("PATはKeychainに保存され、api.github.com以外へは送られません。必要な権限は、対象リポジトリへのContents読み書き、workflowを置く場合はWorkflows読み書き、新規作成する場合はAdministration読み書き、ビルド確認にActions読み取りです。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                Button(isTesting ? "確認中…" : "接続をテスト") {
                                    Task { await testConnection() }
                                }
                                .frame(minHeight: 44)
                                .disabled(store.token.isEmpty || isTesting)

                                if !message.isEmpty {
                                    HStack(alignment: .top, spacing: Theme.spaceS) {
                                        Image(systemName: messageIsError
                                              ? "exclamationmark.triangle.fill"
                                              : "checkmark.circle.fill")
                                            .foregroundStyle(messageIsError
                                                             ? Theme.accent : Color.secondary)
                                            .accessibilityHidden(true)
                                        Text(message)
                                            .font(.subheadline)
                                    }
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
                                        value: store.selectedRepo.isEmpty ? "未選択" : store.selectedRepo)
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
