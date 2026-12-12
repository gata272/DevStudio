# GHEditor（DevStudio）

自作アプリ開発の道具を1つに合わせたiOSアプリ。
GHアップローダ・出荷前検査・配布ソース生成の後継で、元のアプリとリポジトリはそのまま残しています。

## できること

- **アップロード**: 現在のリポジトリを画面最上部に常時表示し、タップで検索付き一覧から即切り替え。
  最近使ったリポジトリはチップで1タップ切替。ZIP展開（隠しファイル含む）→1コミットで
  アップロードまで。リポジトリの新規作成も切替シートからできます。
- **ビルド**: 選択中リポジトリの過去のビルド履歴（直近30件）。ジョブとステップの成否、
  成果物IPAの取得・共有、失敗時のログアーカイブ（ZIP）取得とエラー行の表示。
  アップロード直後は、そのコミットのランを自動で開きます。
- **検査**: IPA／プロジェクトZIPの出荷前検査。.appex混入、空白アイコン、scheme不一致、
  ゴミファイル、秘密情報パターン（値は表示しない）、サイズ内訳。判定の絞り込みと要約コピー付き。
- **ソース**: GitHub ReleaseのIPAからSideStore／LiveContainer／AltStore互換の `apps.json` を生成。
  必須フィールド検証、コピー・共有、SideStore／AltStoreへの追加リンク付き。
- **設定**: GitHub PATの保管（Keychainのみ、`api.github.com` 以外へ送りません）と接続テスト。

## ビルド

`ios/` 以下にSwiftUIアプリのソースがあります（iOS 17以降、外部依存なし）。
GitHub Actions（`.github/workflows/build-ipa.yml`）が未署名IPAをビルドし、成果物として添付します。
タグ（`v*`）を打つとReleaseにも添付されます。受け取ったIPAはLiveContainerへ入れて使ってください。
アイコンはビルド時に生成されます。

PATに必要な権限: 対象リポジトリへのContents読み書き、workflowを置く場合はWorkflows読み書き、
リポジトリを新規作成する場合はAdministration読み書き、ビルド確認にActions読み取り。

## データ

PATはKeychain、選択中のリポジトリと最近使った一覧は端末内、配布ソースの設定はアプリ内JSONのみです。
検査対象ファイルは端末の外へ送られません。

## 元になったアプリ

- GHアップローダ（ZIPアップロード、Actions監視、IPA取得）
- [出荷前検査](https://github.com/gata272/Temporary)
- [配布ソース生成](https://github.com/gata272/Temporary5)
