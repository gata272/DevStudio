import SwiftUI

/// 現在のリポジトリの常時表示。アップロードタブとビルドタブで共通に使う。
/// GHUploaderの不満点（リポジトリ指定が閉じたセクションの中）への回答として、
/// 最上部に常時出し、最近使ったものは1タップで切り替えられる。
struct RepoHeaderView: View {
    @EnvironmentObject private var store: AppStore
    /// ブランチ欄を出すか（アップロード先の指定に必要。ビルド履歴では不要）
    var showsBranch: Bool = true

    @State private var showingRepoPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            Card {
                VStack(alignment: .leading, spacing: Theme.spaceM) {
                    Button {
                        showingRepoPicker = true
                    } label: {
                        HStack(spacing: Theme.spaceM) {
                            IconTile(symbol: "folder")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.selectedRepo.isEmpty
                                     ? "リポジトリを選ぶ" : store.selectedRepo)
                                    .font(store.selectedRepo.isEmpty
                                          ? .subheadline.weight(.semibold)
                                          : .subheadline.weight(.semibold).monospaced())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(store.selectedRepo.isEmpty
                                     ? "対象のリポジトリを決めてください"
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

                    if showsBranch {
                        Hairline()

                        HStack(spacing: Theme.spaceM) {
                            Text("ブランチ")
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("main", text: $store.branch)
                                .font(.subheadline.monospaced())
                                .multilineTextAlignment(.trailing)
                                .submitLabel(.done)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .frame(maxWidth: 180)
                                .accessibilityLabel("ブランチ")
                        }
                        .font(.subheadline)
                    }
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
        .sheet(isPresented: $showingRepoPicker) {
            RepoPickerView()
                .environmentObject(store)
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
                // 縦paddingは背景カプセルの前に付ける（後ろのframeだけでは
                // カプセルが文字の高さしかなく、縦に潰れて見える）
                .padding(.vertical, 10)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(isSelected ? Theme.accent : Theme.cardBackground,
                            in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: isSelected ? 0 : 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .pressable()
        .animation(Theme.spring, value: isSelected)
        .accessibilityLabel("\(name) に切り替え")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
