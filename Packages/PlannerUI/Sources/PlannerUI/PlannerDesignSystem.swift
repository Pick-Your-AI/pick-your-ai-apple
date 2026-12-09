import PlannerCore
import SwiftUI

/// Semantic status and evidence tones aligned with Apple Human Interface Guidelines.
///
/// Every tone pairs a distinct geometric SF Symbol silhouette with a semantic system
/// color so status, uncertainty, and failures never rely on color alone (Differentiate
/// Without Color, Monochrome/Tinted modes, and Increased Contrast).
///
/// Domain invariant: `incomplete`, `unknown`, and `critical` (incompatible/failed)
/// always use distinct shapes and labels; `unknown` is never collapsed into `verified`.
public enum PlannerStatusTone: String, Sendable, Equatable, CaseIterable {
    case verified
    case checked
    case incomplete
    case unknown
    case warning
    case critical

    /// Distinct geometric SF Symbol silhouette (seal, info-circle, dashed-circle,
    /// diamond, triangle, octagon) available on iOS/iPadOS 17+ and macOS 14+.
    public var symbolName: String {
        switch self {
        case .verified: "checkmark.seal.fill"
        case .checked: "info.circle.fill"
        case .incomplete: "circle.dashed"
        case .unknown: "questionmark.diamond.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "xmark.octagon.fill"
        }
    }

    public var tintColor: Color {
        switch self {
        case .verified: .green
        case .checked: .teal
        case .incomplete: .secondary
        case .unknown: .orange
        case .warning: .orange
        case .critical: .red
        }
    }

    public static func forDisplayGrade(_ grade: EvidenceDisplayGrade) -> PlannerStatusTone {
        switch grade {
        case .independentlyVerified: .verified
        case .sourceChecked: .checked
        case .userSupplied: .incomplete
        case .estimated: .unknown
        case .unverified: .unknown
        case .unavailable: .critical
        }
    }

    public static func forReviewRequirement(_ requirement: EvidenceReviewRequirement) -> PlannerStatusTone {
        switch requirement {
        case .none: .checked
        case .newerVersionNotice: .checked
        case .reviewSelectedEvidence: .warning
        case .recheckRequired: .critical
        }
    }

    public static func forCompatibility(_ result: EvaluationResult) -> PlannerStatusTone {
        switch result {
        case .valid: .verified
        case .invalid: .critical
        case .indeterminate: .unknown
        }
    }

    public static func forRuleOutcome(_ outcome: EvaluationOutcome) -> PlannerStatusTone {
        switch outcome {
        case .pass: .verified
        case .fail: .critical
        case .unknown: .unknown
        case .skipped: .incomplete
        }
    }

    public static func forSeverity(_ severity: EvaluationSeverity) -> PlannerStatusTone {
        switch severity {
        case .error: .critical
        case .warning: .warning
        case .info: .checked
        }
    }
}

/// Canonical layout and accessibility tokens following Apple HIG metrics.
public enum PlannerMetrics {
    /// Minimum interactive hit target dimension per Apple HIG Accessibility (44x44 pt).
    public static let minimumHitTarget: CGFloat = 44
    /// Corner radius for grouped semantic callout and finding surfaces.
    public static let cardCornerRadius: CGFloat = 12
    /// Standard inner padding for grouped semantic surfaces.
    public static let cardPadding: CGFloat = 12
    /// Maximum readable line width for multi-column desktop/iPad prose blocks.
    public static let readableMaxWidth: CGFloat = 720
}

/// Respects the user's Reduce Motion accessibility preference.
public enum PlannerMotion {
    public static func animation(_ base: Animation = .snappy, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : base
    }
}

/// Non-color-only inline notice banner that pairs a decorative SF Symbol silhouette
/// and optional increased-contrast border with a verbatim or localized `Text` node.
///
/// The `textIdentifier` is attached directly to the `Text` element (and the icon is
/// hidden from assistive trees) so XCUITest `app.staticTexts[id]` queries and
/// VoiceOver announcements see the exact text once without duplicate icon speech.
public struct PlannerNoticeBanner: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let tone: PlannerStatusTone
    private let message: String
    private let textIdentifier: String?

    public init(tone: PlannerStatusTone, message: String, textIdentifier: String? = nil) {
        self.tone = tone
        self.message = message
        self.textIdentifier = textIdentifier
    }

    private var needsExplicitBorder: Bool {
        differentiateWithoutColor || colorSchemeContrast == .increased
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: tone.symbolName)
                .foregroundStyle(tone.tintColor)
                .imageScale(.medium)
                .accessibilityHidden(true)
            messageText
                .foregroundStyle(tone == .critical ? tone.tintColor : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, needsExplicitBorder ? 8 : 0)
        .background {
            if needsExplicitBorder {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(tone.tintColor, lineWidth: 1.5)
            }
        }
    }

    @ViewBuilder
    private var messageText: some View {
        if let textIdentifier {
            Text(message).accessibilityIdentifier(textIdentifier)
        } else {
            Text(message)
        }
    }
}

/// Grouped surface modifier that adapts to Light/Dark materials and adds an explicit
/// border when Increased Contrast or Differentiate Without Color is active.
public struct PlannerSurfaceCardModifier: ViewModifier {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let tone: PlannerStatusTone?

    public init(tone: PlannerStatusTone? = nil) {
        self.tone = tone
    }

    public func body(content: Content) -> some View {
        let highContrast = differentiateWithoutColor || colorSchemeContrast == .increased
        let borderColor = tone?.tintColor ?? .secondary
        content
            .padding(PlannerMetrics.cardPadding)
            .background(
                RoundedRectangle(cornerRadius: PlannerMetrics.cardCornerRadius, style: .continuous)
                    .fill(.quaternary.opacity(0.45))
            )
            .overlay {
                RoundedRectangle(cornerRadius: PlannerMetrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(
                        borderColor.opacity(highContrast ? 0.85 : 0.22),
                        lineWidth: highContrast ? 1.5 : 1
                    )
            }
    }
}

extension View {
    public func plannerSurfaceCard(tone: PlannerStatusTone? = nil) -> some View {
        modifier(PlannerSurfaceCardModifier(tone: tone))
    }
}
