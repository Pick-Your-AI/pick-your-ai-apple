import PlannerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Semantic palette sourced from `Pick-Your-AI/pick-your-ai-brand-kit` v1.0.0
/// (`tokens/tokens.flat.json`).
public enum PlannerBrandPalette {
    public struct AdaptiveHex: Sendable, Equatable {
        public let light: String
        public let dark: String

        public init(light: String, dark: String) {
            self.light = light
            self.dark = dark
        }
    }

    public static let kitVersion = "1.0.0"

    public static let accent = AdaptiveHex(light: "#13775e", dark: "#69e5bd")
    public static let surface = AdaptiveHex(light: "#ffffff", dark: "#101927")
    public static let surfaceSecondary = AdaptiveHex(light: "#eaf0ef", dark: "#15202f")
    public static let border = AdaptiveHex(light: "#cad9d7", dark: "#263441")

    public static let statusPass = AdaptiveHex(light: "#0f5f45", dark: "#83eac0")
    public static let statusPassBorder = AdaptiveHex(light: "#9ecdc0", dark: "#42735d")
    public static let statusPassBackground = AdaptiveHex(light: "#e9f6f1", dark: "#14291f")

    public static let statusInfo = AdaptiveHex(light: "#2b4f86", dark: "#91b8fa")

    public static let statusSkipped = AdaptiveHex(light: "#52716e", dark: "#b9c7cd")
    public static let statusSkippedBorder = AdaptiveHex(light: "#9ebbb4", dark: "#40545a")
    public static let statusSkippedBackground = AdaptiveHex(light: "#eef4f2", dark: "#16222c")

    public static let statusUnknown = AdaptiveHex(light: "#7a4d13", dark: "#f8d09d")
    public static let statusUnknownBorder = AdaptiveHex(light: "#e3c08c", dark: "#80624c")
    public static let statusUnknownBackground = AdaptiveHex(light: "#fdf3e2", dark: "#33291f")

    public static let statusFail = AdaptiveHex(light: "#922f2a", dark: "#ffada6")
    public static let statusFailBorder = AdaptiveHex(light: "#e0a7a3", dark: "#805354")
    public static let statusFailBackground = AdaptiveHex(light: "#fdeceb", dark: "#39282d")

    public static let statusSynthetic = AdaptiveHex(light: "#4b3a70", dark: "#cbb6f4")
    public static let statusSyntheticBorder = AdaptiveHex(light: "#c3b6dd", dark: "#595276")
    public static let statusSyntheticBackground = AdaptiveHex(light: "#f1ecfa", dark: "#342e4c")

    public static let allPairs: [AdaptiveHex] = [
        accent,
        surface,
        surfaceSecondary,
        border,
        statusPass,
        statusPassBorder,
        statusPassBackground,
        statusInfo,
        statusSkipped,
        statusSkippedBorder,
        statusSkippedBackground,
        statusUnknown,
        statusUnknownBorder,
        statusUnknownBackground,
        statusFail,
        statusFailBorder,
        statusFailBackground,
        statusSynthetic,
        statusSyntheticBorder,
        statusSyntheticBackground,
    ]

    public static func rgbComponents(hex: String) -> (Double, Double, Double)? {
        let trimmed = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard trimmed.count == 6, let value = UInt32(trimmed, radix: 16) else {
            return nil
        }
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        return (red, green, blue)
    }

    public static func color(for pair: AdaptiveHex) -> Color {
        let lightRGB = rgbComponents(hex: pair.light) ?? (0.0, 0.0, 0.0)
        let darkRGB = rgbComponents(hex: pair.dark) ?? lightRGB
        #if canImport(UIKit)
        return Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? darkRGB : lightRGB
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0)
        })
        #elseif canImport(AppKit)
        return Color(NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb = isDark ? darkRGB : lightRGB
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0)
        })
        #else
        return Color(.sRGB, red: lightRGB.0, green: lightRGB.1, blue: lightRGB.2, opacity: 1.0)
        #endif
    }
}

/// Semantic status and evidence tones aligned with Apple Human Interface Guidelines
/// and `Pick-Your-AI/pick-your-ai-brand-kit` v1.0.0.
///
/// Every tone pairs a distinct geometric SF Symbol silhouette with brand-kit semantic
/// colours so status, uncertainty, and failures never rely on color alone (Differentiate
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
        case .verified: PlannerBrandPalette.color(for: PlannerBrandPalette.statusPass)
        case .checked: PlannerBrandPalette.color(for: PlannerBrandPalette.statusInfo)
        case .incomplete: PlannerBrandPalette.color(for: PlannerBrandPalette.statusSkipped)
        case .unknown, .warning: PlannerBrandPalette.color(for: PlannerBrandPalette.statusUnknown)
        case .critical: PlannerBrandPalette.color(for: PlannerBrandPalette.statusFail)
        }
    }

    public var borderColor: Color {
        switch self {
        case .verified: PlannerBrandPalette.color(for: PlannerBrandPalette.statusPassBorder)
        case .checked: PlannerBrandPalette.color(for: PlannerBrandPalette.border)
        case .incomplete: PlannerBrandPalette.color(for: PlannerBrandPalette.statusSkippedBorder)
        case .unknown, .warning: PlannerBrandPalette.color(for: PlannerBrandPalette.statusUnknownBorder)
        case .critical: PlannerBrandPalette.color(for: PlannerBrandPalette.statusFailBorder)
        }
    }

    public var backgroundColor: Color {
        switch self {
        case .verified: PlannerBrandPalette.color(for: PlannerBrandPalette.statusPassBackground)
        case .checked: PlannerBrandPalette.color(for: PlannerBrandPalette.surfaceSecondary)
        case .incomplete: PlannerBrandPalette.color(for: PlannerBrandPalette.statusSkippedBackground)
        case .unknown, .warning: PlannerBrandPalette.color(for: PlannerBrandPalette.statusUnknownBackground)
        case .critical: PlannerBrandPalette.color(for: PlannerBrandPalette.statusFailBackground)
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
                    .fill(tone.backgroundColor)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(tone.borderColor, lineWidth: 1.5)
                    }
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

/// Grouped surface modifier that adapts to Light/Dark brand-kit tokens and adds an
/// explicit border when Increased Contrast or Differentiate Without Color is active.
public struct PlannerSurfaceCardModifier: ViewModifier {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let tone: PlannerStatusTone?

    public init(tone: PlannerStatusTone? = nil) {
        self.tone = tone
    }

    public func body(content: Content) -> some View {
        let highContrast = differentiateWithoutColor || colorSchemeContrast == .increased
        let fillColor = tone?.backgroundColor ?? PlannerBrandPalette.color(for: PlannerBrandPalette.surfaceSecondary)
        let strokeColor = tone?.borderColor ?? PlannerBrandPalette.color(for: PlannerBrandPalette.border)
        content
            .padding(PlannerMetrics.cardPadding)
            .background(
                RoundedRectangle(cornerRadius: PlannerMetrics.cardCornerRadius, style: .continuous)
                    .fill(fillColor)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PlannerMetrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(
                        strokeColor.opacity(highContrast ? 1.0 : 0.75),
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
