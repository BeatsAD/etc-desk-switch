import SwiftUI

enum DesignTokens {
    static let popoverWidth: CGFloat = 344
    static let prefsDefaultSize = NSSize(width: 680, height: 700)
    static let prefsMinSize = NSSize(width: 640, height: 560)
    static let cardCorner: CGFloat = 10
    static let smallCorner: CGFloat = 7
    static let fieldWidth: CGFloat = 280
    static let pickerWidth: CGFloat = 180

    static let cardBackground = Color.primary.opacity(0.055)
    static let cardBorder = Color.primary.opacity(0.10)
    static let subtleHover = Color.primary.opacity(0.06)
}

struct StatusPill: View {
    let text: String
    let tint: Color
    var dot: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if dot {
                Circle()
                    .fill(tint)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

struct SettingLabel: View {
    let title: String
    let tip: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            InfoTip(text: tip)
        }
    }
}

struct FeedbackToastView: View {
    let message: FeedbackMessage
    var compact: Bool = false

    private var tint: Color {
        switch message.level {
        case .success: return .green
        case .info: return .accentColor
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var symbolName: String {
        switch message.level {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.circle.fill"
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbolName)
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 1) {
                Text(message.text)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let detail = message.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 6 : 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("etc.common.feedbackToast")
    }
}

struct CardContainer<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .background(DesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: DesignTokens.cardCorner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.cardCorner, style: .continuous)
                    .strokeBorder(DesignTokens.cardBorder, lineWidth: 0.6)
            )
    }
}
