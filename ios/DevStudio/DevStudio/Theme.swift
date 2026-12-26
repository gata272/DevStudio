import SwiftUI
import UIKit

/// 共通テーマ。開発道具らしい精密さが署名:
/// 状態は StatusMark ひとつで表し、数値・識別子はモノスペース、
/// 区切りは細い線、強い色は青（失敗だけ赤）に絞る。
/// ガラス／素材は浮遊する操作部品だけに使い、本文・一覧は静かな面に置く。
enum Theme {
    static let accent = Color(uiColor: .systemBlue)
    static let accentSoft = accent.opacity(0.12)
    /// 失敗・警告だけに使う赤（アクセントとは分ける）
    static let danger = Color(uiColor: .systemRed)
    static let dangerSoft = danger.opacity(0.10)

    /// 余白。グループ間（spaceL〜XL）は内側（spaceS〜M）の約2倍にする。
    static let spaceXS: CGFloat = 4
    static let spaceS: CGFloat = 6
    static let spaceM: CGFloat = 12
    static let spaceL: CGFloat = 20
    static let spaceXL: CGFloat = 32

    static let radius: CGFloat = 14
    static let radiusSmall: CGFloat = 10

    static let pageBackground = Color(uiColor: .systemGroupedBackground)
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    /// カード内に入れ子にする面（コード・ログ等の差し込み用。箱は2段まで）
    static let insetBackground = Color(uiColor: .tertiarySystemGroupedBackground)
    static let line = Color.primary.opacity(0.10)

    /// 動きの既定。跳ねさせず、速く落ち着かせる。
    static let spring = Animation.spring(response: 0.35, dampingFraction: 1.0)
}

/// 細い区切り線。影や太い枠の代わりに使う。
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Theme.line).frame(height: 1)
    }
}

/// 影を使わず、細い境界線だけで区切る面。
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.spaceM
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 1)
            )
    }
}

/// セクション見出し。右端の補足はモノスペース数字で静かに添える。
struct SectionLabel: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceM) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, Theme.spaceXS)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// ラベルと値を左右に並べる行。値は等幅数字、識別子はモノスペース。
struct InfoRow: View {
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceM) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(mono ? .subheadline.monospaced() : .subheadline)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label)、\(value)")
    }
}

// MARK: - 状態表示（署名）

/// アプリ全体の状態表現。ビルド・ジョブ・ステップ・検査判定を同じ記号で表す。
/// 成功は色を付けず静かに、失敗だけ赤、進行中だけ青が動く。
enum StatusKind {
    case running   // 実行中・取得中
    case success
    case failure
    case warning
    case info
    case neutral   // 中止・省略・未実施など

    var symbol: String {
        switch self {
        case .running: return "circle.dotted"
        case .success: return "checkmark.circle.fill"
        case .failure: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle"
        case .neutral: return "minus.circle"
        }
    }

    var accessibilityText: String {
        switch self {
        case .running: return "実行中"
        case .success: return "成功"
        case .failure: return "失敗"
        case .warning: return "警告"
        case .info: return "情報"
        case .neutral: return "中止または未実施"
        }
    }

    var color: Color {
        switch self {
        case .running: return Theme.accent
        case .failure, .warning: return Theme.danger
        case .success, .info, .neutral: return .secondary
        }
    }
}

/// 状態アイコン。進行中はスピナー、それ以外は SF Symbols。
struct StatusMark: View {
    let kind: StatusKind
    var small: Bool = false
    @ScaledMetric(relativeTo: .body) private var markWidth: CGFloat = 20
    @ScaledMetric(relativeTo: .caption) private var smallMarkWidth: CGFloat = 16

    var body: some View {
        Group {
            if kind == .running {
                ProgressView().controlSize(small ? .mini : .small)
            } else {
                Image(systemName: kind.symbol)
                    .font(small ? .caption : .body)
                    .foregroundStyle(kind.color)
            }
        }
        .frame(width: small ? smallMarkWidth : markWidth)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.accessibilityText)
    }
}

/// 状態アイコン＋短いラベル（行の右端など）。
struct StatusLabel: View {
    let kind: StatusKind
    let text: String

    var body: some View {
        HStack(spacing: Theme.spaceXS) {
            StatusMark(kind: kind, small: true)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(kind == .failure || kind == .warning
                                 ? Theme.danger : Color.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// 通知・結果の1行。左の細いレールで種類を示し、面は塗らない。
struct NoticeRow: View {
    let kind: StatusKind
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceS) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(kind == .failure || kind == .warning
                      ? Theme.danger : Theme.accent.opacity(0.55))
                .frame(width: 3)
            Text(text)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.accessibilityText)。\(text)")
    }
}

/// 空状態。説明はここだけに置き、次の一手のボタンを添える。
struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var buttonTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.spaceM) {
            Image(systemName: symbol)
                .font(.largeTitle.weight(.light))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let buttonTitle, let action {
                Button(buttonTitle) { action() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, Theme.spaceM)
                    .frame(minHeight: 44)
                    .primaryButton()
            }
        }
        .padding(Theme.spaceL)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 読み込み中の1行。
struct LoadingRow: View {
    let text: String

    var body: some View {
        HStack(spacing: Theme.spaceM) {
            ProgressView().controlSize(.small)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// ラベル付き入力欄。下線は細い線1本だけ。識別子はモノスペース。
struct LabeledField: View {
    let label: String
    @Binding var text: String
    var mono: Bool = false
    var secure: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Group {
                if secure {
                    SecureField(label, text: $text)
                } else {
                    TextField(label, text: $text)
                }
            }
            .font(mono ? .subheadline.monospaced() : .subheadline)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .frame(minHeight: 44)
            .accessibilityLabel(label)
            Hairline()
                .accessibilityHidden(true)
        }
    }
}

/// アイコンを静かな角丸の面に置く小さな部品（行の先頭用）。
struct IconTile: View {
    let symbol: String
    var filled: Bool = false
    @ScaledMetric(relativeTo: .subheadline) private var tileSize: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.subheadline)
            .foregroundStyle(filled ? Color.white : Theme.accent)
            .frame(width: tileSize, height: tileSize)
            .background(filled ? Theme.accent : Theme.accentSoft,
                        in: RoundedRectangle(cornerRadius: Theme.radiusSmall,
                                             style: .continuous))
            .accessibilityHidden(true)
    }
}

/// 割合を細いバーで示す（サイズ内訳など）。数値の補助にだけ使う。
struct ProportionBar: View {
    /// 0...1
    let ratio: Double
    var accessibilityLabelText: String = "割合"
    @ScaledMetric(relativeTo: .caption) private var barHeight: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(Theme.accent.opacity(0.75))
                    .frame(width: max(3, geo.size.width * min(max(ratio, 0), 1)))
            }
        }
        .frame(height: barHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(Format.percent(min(max(ratio, 0), 1)))
    }
}

enum Format {
    static func bytes(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }

    static let dateOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy年M月d日(E)"
        return f
    }()

    static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Tokyo")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func percent(_ ratio: Double) -> String {
        String(format: "%.1f%%", ratio * 100)
    }
}

/// 主ボタン。iOS 17 の標準形に統一する（ガラスは使わない）。
struct PrimaryButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.buttonStyle(.borderedProminent).tint(Theme.accent)
    }
}

extension View {
    func primaryButton() -> some View {
        modifier(PrimaryButtonModifier())
    }
}

/// 押した瞬間に少し縮むボタン。タップの手応えを即時に返す。
struct PressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Theme.spring, value: configuration.isPressed)
    }
}

extension View {
    func pressable() -> some View { buttonStyle(PressableButtonStyle()) }
}
