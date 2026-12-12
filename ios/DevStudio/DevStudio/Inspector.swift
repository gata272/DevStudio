import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 解析結果モデル

struct InspectionCheck: Identifiable, Sendable {
    enum Level: Sendable { case ok, warn, info }
    let id = UUID()
    let level: Level
    let title: String
    let detail: String
}

struct InspectionReport: Sendable {
    var fileName: String = ""
    var archiveSize: Int = 0
    var entryCount: Int = 0
    var totalUncompressed: Int = 0
    var isIPA: Bool = false
    var appName: String? = nil
    var displayName: String? = nil
    var bundleID: String? = nil
    var version: String? = nil
    var build: String? = nil
    var minimumOS: String? = nil
    var privacyKeys: [String] = []
    var extensionNames: [String] = []
    var largestFiles: [(name: String, size: Int)] = []
    var extensionBreakdown: [(ext: String, size: Int, count: Int)] = []
    var checks: [InspectionCheck] = []
}

// MARK: - 解析ロジック（バックグラウンド実行）

enum Inspector {
    static func analyze(fileName: String, data: Data) throws -> InspectionReport {
        let zip = try ZipArchive(data: data)
        let files = zip.entries.filter { !$0.isDirectory }
        var report = InspectionReport()
        report.fileName = fileName
        report.archiveSize = data.count
        report.entryCount = files.count
        report.totalUncompressed = files.reduce(0) { $0 + $1.uncompressedSize }

        // Payload/<App>.app/Info.plist を探す
        let infoPlist = files
            .filter { $0.name.hasPrefix("Payload/") && $0.name.hasSuffix(".app/Info.plist") }
            .sorted { $0.name.count < $1.name.count }
            .first
        report.isIPA = infoPlist != nil

        if let infoPlist {
            let components = infoPlist.name.split(separator: "/")
            if components.count >= 2 { report.appName = String(components[1]) }
            if let plistData = try? zip.extract(infoPlist, from: data),
               let object = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
               let dict = object as? [String: Any] {
                report.displayName = (dict["CFBundleDisplayName"] as? String)
                    ?? (dict["CFBundleName"] as? String)
                report.bundleID = dict["CFBundleIdentifier"] as? String
                report.version = dict["CFBundleShortVersionString"] as? String
                report.build = dict["CFBundleVersion"] as? String
                report.minimumOS = dict["MinimumOSVersion"] as? String
                report.privacyKeys = dict.keys
                    .filter { $0.hasPrefix("NS") && $0.hasSuffix("UsageDescription") }
                    .sorted()
            }
        }

        // 拡張（.appex）
        var appex = Set<String>()
        for entry in files {
            for part in entry.name.split(separator: "/") where part.hasSuffix(".appex") {
                appex.insert(String(part))
            }
        }
        report.extensionNames = appex.sorted()

        // サイズ内訳
        report.largestFiles = files
            .sorted { $0.uncompressedSize > $1.uncompressedSize }
            .prefix(8)
            .map { (name: $0.name, size: $0.uncompressedSize) }
        var byExt: [String: (size: Int, count: Int)] = [:]
        for entry in files {
            let ext = entry.pathExtension.isEmpty ? "(なし)" : entry.pathExtension
            var current = byExt[ext] ?? (0, 0)
            current.size += entry.uncompressedSize
            current.count += 1
            byExt[ext] = current
        }
        report.extensionBreakdown = byExt
            .map { (ext: $0.key, size: $0.value.size, count: $0.value.count) }
            .sorted { $0.size > $1.size }
            .prefix(8)
            .map { $0 }

        report.checks = makeChecks(zip: zip, files: files, data: data, report: report)
        return report
    }

    private static func makeChecks(zip: ZipArchive, files: [ZipEntry],
                                   data: Data, report: InspectionReport) -> [InspectionCheck] {
        var checks: [InspectionCheck] = []

        // 構造
        if report.isIPA {
            checks.append(.init(level: .ok, title: "IPA構造",
                                detail: "Payload/\(report.appName ?? "?") を確認しました"))
        } else if files.contains(where: { $0.name.contains(".xcodeproj/") }) {
            checks.append(.init(level: .info, title: "プロジェクトZIP",
                                detail: ".xcodeproj を含むため、ソース一式として検査しました"))
        } else {
            checks.append(.init(level: .info, title: "通常のZIP",
                                detail: "Payload/…app/Info.plist がないため、IPAとしては扱いません"))
        }

        // .appex 混入（LiveContainerでは拡張が登録されない）
        if report.extensionNames.isEmpty {
            checks.append(.init(level: .ok, title: "アプリ拡張（.appex）",
                                detail: "含まれていません"))
        } else {
            checks.append(.init(level: .warn, title: "アプリ拡張（.appex）が \(report.extensionNames.count) 件",
                                detail: report.extensionNames.joined(separator: ", ")
                                    + " — LiveContainerではウィジェット等の拡張は登録されません"))
        }

        // アイコン
        let hasIconFile = files.contains {
            $0.fileName.lowercased().contains("appicon") && $0.pathExtension == "png"
        }
        if report.isIPA {
            checks.append(hasIconFile
                ? .init(level: .ok, title: "アプリアイコン", detail: "アイコン画像を確認しました")
                : .init(level: .warn, title: "アプリアイコンが見当たりません",
                        detail: "LiveContainerで空白アイコンになる可能性があります"))
        }

        // ゴミファイル
        let junk = files.filter {
            $0.fileName == ".DS_Store" || $0.fileName == "Thumbs.db"
                || $0.name.contains("__MACOSX/") || $0.name.contains("/.git/")
                || $0.name.hasPrefix(".git/")
        }
        if junk.isEmpty {
            checks.append(.init(level: .ok, title: "ゴミファイル", detail: ".DS_Store等はありません"))
        } else {
            checks.append(.init(level: .warn, title: "ゴミファイルが \(junk.count) 件",
                                detail: junk.prefix(5).map(\.name).joined(separator: ", ")))
        }

        // ドットファイル（GHUploader / iOS Files 対策の確認）
        let hasWorkflow = files.contains { $0.name.contains(".github/workflows/") }
        if hasWorkflow {
            checks.append(.init(level: .ok, title: ".github/workflows",
                                detail: "Actionsのworkflowが含まれています"))
            // workflowのschemeと .xcscheme の照合
            let schemeNames = files
                .filter { $0.pathExtension == "xcscheme" }
                .map { ($0.fileName as NSString).deletingPathExtension }
            var workflowSchemes: [String] = []
            for entry in files where entry.name.contains(".github/workflows/")
                && (entry.pathExtension == "yml" || entry.pathExtension == "yaml")
                && entry.uncompressedSize < 200_000 {
                if let text = extractText(zip, entry, data) {
                    workflowSchemes += matches(of: #"-scheme\s+([A-Za-z0-9_\-]+)"#, in: text)
                }
            }
            for scheme in Set(workflowSchemes) where !schemeNames.isEmpty && !schemeNames.contains(scheme) {
                checks.append(.init(level: .warn, title: "scheme名の不一致の疑い",
                                    detail: "workflowは「\(scheme)」を指定していますが、.xcscheme は \(schemeNames.joined(separator: ", ")) です"))
            }
        }

        // 秘密情報パターン（値は表示しない）
        let secretHits = scanSecrets(zip: zip, files: files, data: data)
        if secretHits.isEmpty {
            checks.append(.init(level: .ok, title: "秘密情報のパターン",
                                detail: "トークン・鍵らしい文字列は見つかりませんでした"))
        } else {
            for hit in secretHits.prefix(10) {
                checks.append(.init(level: .warn, title: "秘密情報の疑い: \(hit.label)",
                                    detail: hit.file + "（値は表示していません）"))
            }
        }

        // プライバシーキー
        if !report.privacyKeys.isEmpty {
            checks.append(.init(level: .info, title: "プライバシー説明キー \(report.privacyKeys.count) 件",
                                detail: report.privacyKeys.joined(separator: ", ")))
        }

        return checks
    }

    private static func extractText(_ zip: ZipArchive, _ entry: ZipEntry, _ data: Data) -> String? {
        guard let raw = try? zip.extract(entry, from: data) else { return nil }
        return String(data: raw, encoding: .utf8)
    }

    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }

    private struct SecretHit { let label: String; let file: String }

    private static func scanSecrets(zip: ZipArchive, files: [ZipEntry], data: Data) -> [SecretHit] {
        let patterns: [(label: String, regex: String)] = [
            ("GitHubトークン", #"gh[pousr]_[A-Za-z0-9]{20,}"#),
            ("GitHub fine-grained PAT", #"github_pat_[A-Za-z0-9_]{20,}"#),
            ("AWSアクセスキー", #"AKIA[0-9A-Z]{16}"#),
            ("秘密鍵", #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
            ("Slackトークン", #"xox[baprs]-[A-Za-z0-9\-]{10,}"#),
            ("APIキー代入", #"(?i)(api[_-]?key|secret|password)\s*[:=]\s*["'][^"']{8,}["']"#),
        ]
        let textExtensions: Set<String> = ["plist", "json", "txt", "swift", "yml", "yaml",
                                           "xml", "entitlements", "pbxproj", "md", "sh", "js", "ts"]
        var hits: [SecretHit] = []
        for entry in files where entry.uncompressedSize > 0 && entry.uncompressedSize < 2_000_000
            && textExtensions.contains(entry.pathExtension) {
            guard let text = extractText(zip, entry, data) else { continue }
            for pattern in patterns
            where text.range(of: pattern.regex, options: .regularExpression) != nil {
                hits.append(SecretHit(label: pattern.label, file: entry.name))
            }
            if hits.count >= 20 { break }
        }
        return hits
    }
}
