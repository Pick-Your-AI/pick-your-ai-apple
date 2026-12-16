import Foundation
import PlannerCore
import SwiftUI
import XCTest
@testable import PlannerUI

final class PlannerPresentationTests: XCTestCase {
    private func presentation(_ identifier: String) -> PlannerPresentationLocale {
        PlannerPresentationLocale(Locale(identifier: identifier))
    }

    /// Foundation may wrap a `%@` argument in FSI/PDI isolates in right-to-left
    /// formats. Those keep the digits' direction and are expected; strip them
    /// only to compare the visible words.
    private func visible(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
    }

    // MARK: Themes

    func testAppearanceKeepsCanonicalStoredValuesAndFollowsTheDeviceByDefault() {
        XCTAssertEqual(PlannerAppearance.allCases.map(\.rawValue), ["system", "light", "dark"])
        XCTAssertNil(PlannerAppearance.system.colorScheme)
        XCTAssertEqual(PlannerAppearance.light.colorScheme, .light)
        XCTAssertEqual(PlannerAppearance.dark.colorScheme, .dark)
        for stored in [nil, "", "Dark", "sepia", "light "] {
            XCTAssertEqual(PlannerAppearance(storedValue: stored), .system, String(describing: stored))
        }
        XCTAssertEqual(PlannerAppearance(storedValue: "dark"), .dark)
    }

    // MARK: Language and direction

    func testCopyLanguageFallsBackToEnglishWhileDirectionFollowsTheLocale() {
        let cases: [(String, String, LayoutDirection)] = [
            ("en_US", "en", .leftToRight), ("de_DE", "de", .leftToRight),
            ("ar_EG", "ar", .rightToLeft), ("ar", "ar", .rightToLeft),
            ("he_IL", "en", .rightToLeft), ("fa_IR", "en", .rightToLeft),
            ("fr_FR", "en", .leftToRight), ("ja_JP", "en", .leftToRight),
        ]
        for (identifier, language, direction) in cases {
            let value = presentation(identifier)
            XCTAssertEqual(value.copyLanguage, language, identifier)
            XCTAssertEqual(value.layoutDirection, direction, identifier)
            XCTAssertNotNil(value.bundle, identifier)
        }
    }

    // MARK: Units

    func testEveryMeterHasAReviewedLabelInEachSupportedLanguage() {
        for language in PlannerPresentationLocale.supportedLanguages {
            let value = presentation(language)
            var labels = Set<String>()
            for meter in PriceMeter.allCases {
                let label = value.label(for: meter)
                XCTAssertEqual(label.id, meter, "\(language) \(meter)")
                XCTAssertFalse(label.label.isEmpty, "\(language) \(meter)")
                XCTAssertNotEqual(label.label, meter.rawValue, "\(language) \(meter)")
                XCTAssertNotEqual(label.label, "meter.\(meter.rawValue)", "\(language) \(meter)")
                labels.insert(label.label)
            }
            // Distinct meters never collapse into one visible label.
            XCTAssertEqual(labels.count, PriceMeter.allCases.count, language)
        }
    }

    func testTablesMatchTheEnglishSourceCopy() {
        let english = presentation("en_US")
        for meter in PriceMeter.allCases {
            XCTAssertEqual(english.label(for: meter).label, PlannerPresentationLocale.englishMeterLabels[meter], meter.rawValue)
        }
        XCTAssertEqual(PlannerPresentationLocale.englishMeterLabels.count, PriceMeter.allCases.count)
        XCTAssertEqual(presentation("de_DE").label(for: .gpuHour).label, "pro GPU-Stunde")
        XCTAssertEqual(presentation("ar_EG").label(for: .request).label, "لكل طلب")
        // Unsupported languages fall back to English labels.
        XCTAssertEqual(presentation("fr_FR").label(for: .oneTime).label, "one-time")
    }

    func testRateKeepsExactAmountCurrencyAndCanonicalMeterAcrossLocales() throws {
        let price = try ContractMoney(amount: ContractDecimal("0.250000"), currency: "USD")
        // Sorted keys keep the comparison about values, not dictionary order.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(price)

        let english = try presentation("en_US").rate(price, per: .inputTokens1M)
        XCTAssertEqual(english.amount, "0.250000")
        XCTAssertEqual(english.currencyCode, "USD")
        XCTAssertEqual(english.meter.id, .inputTokens1M)
        XCTAssertEqual(english.meter.label, "per million input tokens")
        XCTAssertEqual(english.accessibilityText, "0.250000 USD per million input tokens")
        XCTAssertEqual(english.text, "\u{2068}0.250000\u{2069} \u{2068}USD\u{2069} \u{2068}per million input tokens\u{2069}")

        let german = try presentation("de_DE").rate(price, per: .inputTokens1M)
        XCTAssertEqual(german.amount, "0,250000")
        XCTAssertEqual(german.currencyCode, "USD")
        XCTAssertEqual(german.meter.label, "pro Million Eingabe-Tokens")

        let arabic = try presentation("ar_EG@numbers=arab").rate(price, per: .inputTokens1M)
        XCTAssertEqual(arabic.amount, "٠٫٢٥٠٠٠٠")
        XCTAssertEqual(arabic.currencyCode, "USD")
        XCTAssertEqual(arabic.meter.label, "لكل مليون رمز إدخال")

        // The display changes; identity, arithmetic and stored bytes do not.
        XCTAssertEqual(english.meter, german.meter)
        XCTAssertEqual(german.meter, arabic.meter)
        XCTAssertEqual(english.meter.id.rawValue, "input_tokens_1m")
        XCTAssertEqual(try encoder.encode(price), bytes)
        XCTAssertEqual((price.amount + price.amount).rawValue, "0.5")
    }

    func testUnsupportedNumberingSystemsFailWithoutAGuessedRate() throws {
        let price = try ContractMoney(amount: ContractDecimal("12.5"), currency: "EUR")
        XCTAssertThrowsError(try presentation("en_US@numbers=roman").rate(price, per: .request)) {
            XCTAssertEqual($0 as? ExactDecimalFormatter.FormattingError, .unsupportedNumberingSystem)
        }
        XCTAssertEqual(try presentation("de_DE").rate(price, per: .request).amount, "12,5")
    }

    // MARK: Plurals

    func testEnglishAndGermanChooseSingularAndPluralForms() {
        let english = presentation("en_US")
        XCTAssertEqual(english.text(.unreadableDraftsPreserved, count: 1),
                       "1 unreadable draft was preserved in storage. It has not been deleted.")
        XCTAssertEqual(english.text(.unreadableDraftsPreserved, count: 2),
                       "2 unreadable drafts were preserved in storage. They have not been deleted.")
        XCTAssertEqual(english.text(.unreadableRevisionsPreserved, count: 1), "1 unreadable revision was preserved.")
        XCTAssertEqual(english.text(.unreadableRevisionsPreserved, count: 1_200), "1,200 unreadable revisions were preserved.")

        let german = presentation("de_DE")
        XCTAssertEqual(german.text(.unreadableDraftsPreserved, count: 1),
                       "1 unlesbarer Entwurf wurde im Speicher aufbewahrt. Er wurde nicht gelöscht.")
        XCTAssertEqual(german.text(.unreadableDraftsPreserved, count: 5),
                       "5 unlesbare Entwürfe wurden im Speicher aufbewahrt. Sie wurden nicht gelöscht.")
        XCTAssertEqual(german.text(.unreadableRevisionsPreserved, count: 1_200), "1.200 unlesbare Revisionen wurden aufbewahrt.")
    }

    func testArabicUsesAllSixPluralCategories() {
        let arabic = presentation("ar_EG")
        func drafts(_ count: Int) -> String { visible(arabic.text(.unreadableDraftsPreserved, count: count)) }
        XCTAssertTrue(drafts(1).hasPrefix("مسودة واحدة"), drafts(1))
        XCTAssertTrue(drafts(2).hasPrefix("مسودتان"), drafts(2))
        for few in [3, 10] {
            XCTAssertTrue(drafts(few).contains("مسودات"), drafts(few))
            XCTAssertTrue(drafts(few).hasPrefix(arabic.count(few)), drafts(few))
        }
        for manyOrOther in [0, 11, 99, 100, 101] {
            XCTAssertFalse(drafts(manyOrOther).contains("مسودات"), drafts(manyOrOther))
            XCTAssertTrue(drafts(manyOrOther).hasPrefix(arabic.count(manyOrOther)), drafts(manyOrOther))
        }
        XCTAssertTrue(visible(arabic.text(.unreadableRevisionsPreserved, count: 2)).hasPrefix("مراجعتان"))
    }

    func testCountsUseTheLocaleDigitsAndUnsupportedLanguagesFallBackToEnglishForms() {
        let arabicDigits = presentation("ar_EG@numbers=arab")
        XCTAssertEqual(arabicDigits.count(12), "١٢")
        XCTAssertTrue(visible(arabicDigits.text(.unreadableDraftsPreserved, count: 12)).hasPrefix("١٢"))

        let french = presentation("fr_FR")
        XCTAssertEqual(french.copyLanguage, "en")
        let text = visible(french.text(.unreadableDraftsPreserved, count: 2))
        XCTAssertTrue(text.hasSuffix("unreadable drafts were preserved in storage. They have not been deleted."), text)
    }

    func testEveryCountedNoticeIsPresentInEachTable() {
        for language in PlannerPresentationLocale.supportedLanguages {
            let value = presentation(language)
            guard let bundle = value.bundle else { return XCTFail(language) }
            for notice in PlannerPresentationLocale.CountedNotice.allCases {
                let format = bundle.localizedString(forKey: notice.rawValue, value: "missing", table: PlannerPresentationLocale.table)
                XCTAssertNotEqual(format, "missing", "\(language) \(notice)")
                for count in [0, 1, 2, 5, 11, 100] {
                    XCTAssertFalse(value.text(notice, count: count).contains("%"), "\(language) \(notice) \(count)")
                }
            }
        }
    }
}
