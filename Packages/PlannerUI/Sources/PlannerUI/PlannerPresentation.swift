import Foundation
import PlannerCore
import SwiftUI

/// A person's appearance choice. The raw values are the canonical stored
/// identifiers; display copy for them belongs to the settings screen that offers
/// the choice. `system` follows the device and is the default.
public enum PlannerAppearance: String, CaseIterable, Sendable {
    case system, light, dark

    /// Reads a stored value. Unknown or missing values follow the device instead
    /// of guessing a theme or failing.
    public init(storedValue: String?) {
        self = storedValue.flatMap(Self.init(rawValue:)) ?? .system
    }

    /// `nil` leaves the device's light/dark setting in charge.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Chooses the copy table and layout direction for one locale. Values are
/// immutable, so a locale change produces a new value instead of mutating
/// process-wide language preferences or a shared translated-string cache.
public struct PlannerPresentationLocale: Sendable {
    /// The languages with reviewed presentation tables. Every other language
    /// falls back to English copy while keeping its own numbers and direction.
    public static let supportedLanguages = ["en", "de", "ar"]

    public let locale: Locale

    public init(_ locale: Locale) { self.locale = locale }

    /// The table language for this locale: its language when supported,
    /// otherwise English.
    public var copyLanguage: String {
        let requested = locale.language.languageCode?.identifier ?? "en"
        return Self.supportedLanguages.contains(requested) ? requested : "en"
    }

    /// Follows the locale's language, so Arabic, Hebrew, Persian and Urdu lay
    /// out right to left even when their copy falls back to English.
    public var layoutDirection: LayoutDirection {
        locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }

    var bundle: Bundle? {
        guard let path = Bundle.module.path(forResource: copyLanguage, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }

    /// Looks up closed presentation copy. Only fixed keys from this package are
    /// looked up; data values never become keys or format strings. A missing
    /// key returns `fallback` (English source copy) rather than the key.
    func copy(_ key: String, fallback: String) -> String {
        bundle?.localizedString(forKey: key, value: fallback, table: Self.table) ?? fallback
    }

    static let table = "PlannerPresentation"

    // MARK: Counts

    /// Counted notices with plural forms for each supported language.
    public enum CountedNotice: String, CaseIterable, Sendable {
        case unreadableDraftsPreserved = "notice.unreadable-drafts-preserved"
        case unreadableRevisionsPreserved = "notice.unreadable-revisions-preserved"

        fileprivate func english(_ count: String, one: Bool) -> String {
            switch self {
            case .unreadableDraftsPreserved:
                one ? "\(count) unreadable draft was preserved in storage. It has not been deleted."
                    : "\(count) unreadable drafts were preserved in storage. They have not been deleted."
            case .unreadableRevisionsPreserved:
                one ? "\(count) unreadable revision was preserved."
                    : "\(count) unreadable revisions were preserved."
            }
        }
    }

    /// Formats a count with this locale's digits and grouping.
    public func count(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Chooses the language's plural form for `value` (for example Arabic's
    /// zero, one, two, few, many and other forms) and inserts the count in this
    /// locale's digits. The table's first argument selects the form; the second
    /// is the already formatted count.
    public func text(_ notice: CountedNotice, count value: Int) -> String {
        let formatted = count(value)
        let fallback = notice.english(formatted, one: value == 1)
        guard let bundle else { return fallback }
        let missing = "\u{0}missing"
        let format = bundle.localizedString(forKey: notice.rawValue, value: missing, table: Self.table)
        guard format != missing else { return fallback }
        // The tables declare the selector as `lld`, so pass a 64-bit value.
        return String(format: format, locale: locale, Int64(value), formatted)
    }

    // MARK: Units

    /// The display label for a price meter. The canonical meter identifier is
    /// kept alongside it and remains the only value used for storage and math.
    public func label(for meter: PriceMeter) -> LabeledIdentifier<PriceMeter> {
        LabeledIdentifier(id: meter, label: copy("meter.\(meter.rawValue)", fallback: Self.englishMeterLabels[meter] ?? meter.rawValue))
    }

    static let englishMeterLabels: [PriceMeter: String] = [
        .inputTokens1M: "per million input tokens",
        .outputTokens1M: "per million output tokens",
        .cachedInputTokens1M: "per million cached input tokens",
        .embeddingTokens1M: "per million embedding tokens",
        .request: "per request",
        .gpuHour: "per GPU hour",
        .cpuHour: "per CPU hour",
        .storageGBMonth: "per GB of storage per month",
        .vectorGBMonth: "per GB of vector storage per month",
        .agentRun: "per agent run",
        .seatMonth: "per seat per month",
        .licenseMonth: "per license per month",
        .oneTime: "one-time",
    ]

    /// Presents an exact rate: the localized amount, the unchanged currency
    /// code and the meter label, each kept as its own field.
    public func rate(_ price: ContractMoney, per meter: PriceMeter) throws -> PlannerRatePresentation {
        let money = try ExactDecimalFormatter(locale: locale).presentation(for: price)
        return PlannerRatePresentation(amount: money.amount, currencyCode: money.currencyCode, meter: label(for: meter))
    }
}

/// A rate ready to display. Arithmetic, persistence and export keep using the
/// original `ContractMoney` and `PriceMeter`; none of these fields is parsed back.
public struct PlannerRatePresentation: Equatable, Sendable {
    public let amount: String
    public let currencyCode: String
    public let meter: LabeledIdentifier<PriceMeter>

    /// One line for display. Each value is isolated with FSI/PDI so digits, the
    /// currency code and the label keep their own direction inside RTL text.
    public var text: String {
        "\u{2068}\(amount)\u{2069} \u{2068}\(currencyCode)\u{2069} \u{2068}\(meter.label)\u{2069}"
    }

    /// The same line without direction controls, for VoiceOver.
    public var accessibilityText: String { "\(amount) \(currencyCode) \(meter.label)" }
}

public extension View {
    /// Applies a locale, its layout direction and an appearance choice to a
    /// view hierarchy, so a locale or theme change re-renders with the same data.
    func plannerPresentation(locale: Locale, appearance: PlannerAppearance) -> some View {
        environment(\.locale, locale)
            .environment(\.layoutDirection, PlannerPresentationLocale(locale).layoutDirection)
            .preferredColorScheme(appearance.colorScheme)
    }
}
