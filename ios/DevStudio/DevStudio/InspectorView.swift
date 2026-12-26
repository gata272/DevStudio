import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 画面

struct InspectorView: View {
    /// 判定の絞り込み（Web版と同じ3段階）。
    enum CheckFilter: String, CaseIterable, Identifiable {
        case all = "すべて"
        case attention = "注意・情報"
        case warnOnly = "要修正だけ"
        var id: String { rawValue }

        func includes(_ level: InspectionCheck.Level) -> Bool {
            switch self {
            case .all: return true
            case .attention: return level != .ok
            case .warnOnly: return level == .warn
            }
        }
    }

    @State private var showingImporter = false
    @State private var isAnalyzing = false
    @State private var report: InspectionReport? = nil
    @State private var errorMessage: String? = nil
    @AppStorage("inspector.checkFilter") private var checkFilterRaw: String = CheckFilter.all.rawValue
    private var checkFilter: CheckFilter {
        get { CheckFilter(rawValue: checkFilterRaw) ?? .all }
        set { checkFilterRaw = newValue.rawValue }
    }
    @State private var summaryCopied = false

    var body: some View {
        NavigationStack {
            Group {
                if let report {
                    reportList(report)
                } else {
                    emptyState
                }
            }
            .navigationTitle("検査")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let report {
                    ToolbarItem(placement: .secondaryAction) {
                        Button {
                            copySummary(report)
                        } label: {
                            Label(summaryCopied ? "コピーしました" : "要約をコピー",
                                  systemImage: summaryCopied ? "checkmark" : "doc.on.doc")
                        }
                        .disabled(isAnalyzing)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("IPA / ZIPを選ぶ", systemImage: "folder")
                    }
                    .disabled(isAnalyzing)
                }
            }
            .sheet(isPresented: $showingImporter) {
                DocumentPicker { url in analyze(url: url) }
            }
            .alert("読み込めませんでした", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text((errorMessage ?? "")
                    + "\nIPA / ZIPファイルか確かめて、もう一度選んでください。")
            }
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            symbol: "checkmark.shield",
            title: "IPAやプロジェクトZIPを出荷前に検査します",
            message: ".appexの混入、空白アイコン、ゴミファイル、秘密情報のパターン、サイズ内訳を確認します。ファイルは端末の外へ送られません。",
            buttonTitle: isAnalyzing ? "解析中…" : "IPA / ZIPを選ぶ") {
                if !isAnalyzing { showingImporter = true }
            }
            .background(Theme.pageBackground)
            // 画面のどこをタップしても選べる（ボタンまで指を運ばない）
            .contentShape(Rectangle())
            .onTapGesture { if !isAnalyzing { showingImporter = true } }
    }

    private func reportList(_ report: InspectionReport) -> some View {
        List {
            Section {
                verdictRow(report)
                InfoRow(label: "ファイル", value: report.fileName)
                InfoRow(label: "アーカイブサイズ", value: Format.bytes(report.archiveSize))
                InfoRow(label: "ファイル数", value: "\(report.entryCount)")
                InfoRow(label: "展開後サイズ", value: Format.bytes(report.totalUncompressed))
            } header: {
                Text("概要")
            }

            if report.isIPA {
                Section {
                    if let v = report.displayName { InfoRow(label: "表示名", value: v) }
                    if let v = report.bundleID { InfoRow(label: "Bundle ID", value: v, mono: true) }
                    if let v = report.version {
                        InfoRow(label: "バージョン", value: report.build.map { "\(v) (\($0))" } ?? v)
                    }
                    if let v = report.minimumOS { InfoRow(label: "最低iOS", value: v) }
                } header: {
                    Text("Info.plist")
                }
            }

            Section {
                Picker("判定の絞り込み", selection: Binding(
                    get: { checkFilter },
                    set: { checkFilterRaw = $0.rawValue })) {
                    ForEach(CheckFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
                .listRowSeparator(.hidden)

                let visibleChecks = report.checks.filter { checkFilter.includes($0.level) }
                if visibleChecks.isEmpty {
                    Text("この絞り込みでは表示する判定がありません。「すべて」に戻すと全判定が見えます。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(visibleChecks) { check in
                        HStack(alignment: .top, spacing: Theme.spaceM) {
                            StatusMark(kind: kind(for: check.level))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(check.title)
                                    .font(.subheadline.weight(.medium))
                                    .monospacedDigit()
                                Text(check.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                }
            } header: {
                Text("判定")
            }

            if !report.extensionBreakdown.isEmpty {
                Section {
                    let maxSize = report.extensionBreakdown.map(\.size).max() ?? 1
                    ForEach(report.extensionBreakdown, id: \.ext) { item in
                        VStack(alignment: .leading, spacing: Theme.spaceXS) {
                            InfoRow(label: ".\(item.ext)（\(item.count)件）",
                                    value: Format.bytes(item.size), mono: true)
                            ProportionBar(ratio: maxSize > 0
                                          ? Double(item.size) / Double(maxSize) : 0,
                                          accessibilityLabelText: ".\(item.ext)のサイズ割合")
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("拡張子別のサイズ")
                }
            }

            if !report.largestFiles.isEmpty {
                Section {
                    let maxSize = report.largestFiles.map(\.size).max() ?? 1
                    ForEach(report.largestFiles, id: \.name) { item in
                        VStack(alignment: .leading, spacing: Theme.spaceXS) {
                            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceM) {
                                Text(item.name)
                                    .font(.caption.monospaced())
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(Format.bytes(item.size))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ProportionBar(ratio: maxSize > 0
                                          ? Double(item.size) / Double(maxSize) : 0,
                                          accessibilityLabelText: "\(item.name)のサイズ割合")
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("大きいファイル")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.pageBackground)
        .overlay {
            if isAnalyzing {
                ProgressView("ファイルを解析中…")
                    .padding(Theme.spaceL)
                    .background(.regularMaterial,
                                in: RoundedRectangle(cornerRadius: Theme.radius,
                                                     style: .continuous))
            }
        }
    }

    /// 概要の先頭に置く結論。要修正の件数だけを大きく出す。
    private func verdictRow(_ report: InspectionReport) -> some View {
        let warnCount = report.checks.filter { $0.level == .warn }.count
        return HStack(spacing: Theme.spaceM) {
            StatusMark(kind: warnCount > 0 ? .warning : .success)
            Text(warnCount > 0 ? "要修正 \(warnCount)件" : "要修正はありません")
                .font(.headline)
                .monospacedDigit()
            Spacer()
            Text("\(report.checks.count)項目")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// 検査結果の要約をコピーする（秘密情報の値は含めない）。
    private func copySummary(_ report: InspectionReport) {
        UIPasteboard.general.string = summaryText(report)
        summaryCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            summaryCopied = false
        }
    }

    private func summaryText(_ report: InspectionReport) -> String {
        var lines: [String] = []
        lines.append("出荷前検査: \(report.fileName)")
        lines.append("アーカイブ \(Format.bytes(report.archiveSize)) / "
                     + "\(report.entryCount)ファイル / 展開後 \(Format.bytes(report.totalUncompressed))")
        if let displayName = report.displayName {
            lines.append("表示名: \(displayName)")
        }
        if let bundleID = report.bundleID {
            lines.append("Bundle ID: \(bundleID)")
        }
        if let version = report.version {
            lines.append("バージョン: " + (report.build.map { "\(version) (\($0))" } ?? version))
        }
        let warnCount = report.checks.filter { $0.level == .warn }.count
        lines.append(warnCount > 0 ? "要修正 \(warnCount)件" : "要修正はありません")
        for check in report.checks where check.level != .ok {
            let mark = check.level == .warn ? "要修正" : "情報"
            lines.append("[\(mark)] \(check.title) — \(check.detail)")
        }
        return lines.joined(separator: "\n")
    }

    private func kind(for level: InspectionCheck.Level) -> StatusKind {
        switch level {
        case .ok: return .success
        case .warn: return .warning
        case .info: return .info
        }
    }

    private func analyze(url: URL) {
        isAnalyzing = true
        let name = url.lastPathComponent
        Task {
            do {
                let data = try readScopedData(url)
                let result = try await Task.detached(priority: .userInitiated) {
                    try Inspector.analyze(fileName: name, data: data)
                }.value
                report = result  // 絞り込みは前回のまま（選び直し不要）
                summaryCopied = false
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
            isAnalyzing = false
        }
    }
}
