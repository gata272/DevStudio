import Foundation

/// アップロード用ZIPの展開。検査タブと同じ自前リーダー（ZipArchive）を使うので
/// ZIPFoundation等の外部依存はない。隠しファイル（.github等）も含める。
enum ZipFiles {
    struct Extraction {
        var files: [(path: String, data: Data)] = []
        /// 全ファイル共通の最上位フォルダ（無ければnil）
        var topFolder: String? = nil
        var totalSize: Int { files.reduce(0) { $0 + $1.data.count } }
    }

    static func extract(data: Data, stripTopFolder: Bool) throws -> Extraction {
        let archive = try ZipArchive(data: data)
        var files: [(path: String, data: Data)] = []
        for entry in archive.entries where !entry.isDirectory {
            if entry.name.hasPrefix("__MACOSX/") || entry.fileName == ".DS_Store" { continue }
            let contents = try archive.extract(entry, from: data)
            files.append((entry.name, contents))
        }
        var result = Extraction(files: files)
        if !files.isEmpty {
            let firsts = Set(files.map { $0.path.split(separator: "/").first.map(String.init) ?? "" })
            if firsts.count == 1, let top = firsts.first, !top.isEmpty,
               files.allSatisfy({ $0.path.hasPrefix(top + "/") }) {
                result.topFolder = top
                if stripTopFolder {
                    result.files = files.map { (String($0.path.dropFirst(top.count + 1)), $0.data) }
                        .filter { !$0.path.isEmpty }
                }
            }
        }
        return result
    }

    /// 成果物ZIPの中から最初の .ipa を取り出して一時フォルダに書き出す。
    static func extractFirstIPA(data: Data) throws -> URL {
        let archive = try ZipArchive(data: data)
        for entry in archive.entries where !entry.isDirectory
            && entry.name.lowercased().hasSuffix(".ipa") {
            let contents = try archive.extract(entry, from: data)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(entry.fileName.isEmpty ? "app.ipa" : entry.fileName)
            try contents.write(to: url, options: .atomic)
            return url
        }
        throw GHError(message: "成果物の中にIPAが見つかりませんでした")
    }
}
