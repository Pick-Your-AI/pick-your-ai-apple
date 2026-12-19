import Foundation
import XCTest

/// Inspect a running native application through public XCTest UI automation.
/// Expected strings stay in the test process; the host receives only a group ID.
@MainActor
final class EvidenceRenderingTests: XCTestCase {
    private struct VectorBundle: Decodable {
        let lock: [String: String]
        let schema: String
        let cases: [Vector]
    }
    private struct Vector: Decodable {
        let id: String
        let valid: Bool
        let payloadJSON: String
        let outcome: String?
        let severity: String?
        let visibleText: [String]
    }

    private func vectors() throws -> [Vector] {
        let url = try XCTUnwrap(Bundle(for: EvidenceRenderingTests.self).url(forResource: "evidence-vectors", withExtension: "json"))
        let bundle = try JSONDecoder().decode(VectorBundle.self, from: Data(contentsOf: url))
        XCTAssertEqual(bundle.lock["contract_version"], "1.0.0")
        XCTAssertEqual(bundle.schema, "evaluation-report.schema.json")
        XCTAssertEqual(bundle.cases.count, 41)
        XCTAssertEqual(Set(bundle.cases.map(\.id)).count, 41)
        return bundle.cases
    }

    private func launch(_ group: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--evidence-group", group]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "The actual native host must run in the foreground.")
        #if os(macOS)
        // WindowGroup can launch with only its menu bar. Acquire a real window
        // through its standard command before inspecting the selected fixture.
        if app.windows.count == 0 {
            let fileMenu = app.menuBars.menuBarItems["File"]
            XCTAssertTrue(fileMenu.exists, "The native host must expose its File menu.")
            XCTAssertTrue(fileMenu.isEnabled, "The native host must allow opening its File menu.")
            fileMenu.click()
            let newWindow = fileMenu.menus.menuItems["New Window"]
            XCTAssertTrue(newWindow.exists, "The native host must expose New Window.")
            XCTAssertTrue(newWindow.isEnabled, "The native host must allow a new fixture window.")
            if app.windows.count == 0 {
                newWindow.click()
            } else {
                app.typeKey(.escape, modifierFlags: [])
            }
        }
        #endif
        XCTAssertFalse(app.staticTexts["evidence-harness-error"].exists)
        XCTAssertTrue(app.staticTexts["evidence-harness-case"].waitForExistence(timeout: 10))
        return app
    }

    func testSharedEvidenceVectorsRenderReportedOutcomesSeverityAndEveryPresenceState() throws {
        let accepted = try vectors().filter(\.valid)
        XCTAssertEqual(accepted.count, 32)
        let app = launch("shared")
        defer { app.terminate() }
        for (index, vector) in accepted.enumerated() {
            var expected = vector.visibleText
            if let outcome = vector.outcome, let severity = vector.severity {
                expected += ["Reported rule outcome: \(outcome)", "Severity: \(severity)"]
            } else {
                XCTAssertEqual(vector.id, "evidence/no-findings")
            }
            let text = try assertRendered(app, id: vector.id, index: index, total: accepted.count, contains: expected)
            for other in ["pass", "fail", "unknown", "skipped"] where other != vector.outcome {
                XCTAssertFalse(text.contains("Reported rule outcome: \(other)"), vector.id)
            }
            for other in ["error", "warning", "info"] where other != vector.severity {
                XCTAssertFalse(text.contains("Severity: \(other)"), vector.id)
            }
            if index + 1 < accepted.count { next(app) }
        }
    }

    func testReportedPassAndReadyRemainSeparateFromMissingEvidenceOnCompactAndWideViews() throws {
        let vector = try XCTUnwrap(try vectors().first { $0.id == "evidence/reported-pass-without-support" })
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(vector.payloadJSON.utf8)) as? [String: Any])
        let buildID = try XCTUnwrap(report["build_id"] as? String)
        let revision = try XCTUnwrap(report["build_revision"] as? Int)
        let snapshot = try XCTUnwrap(report["catalog_snapshot_id"] as? String)
        let expected = vector.visibleText + ["Reported compatibility: valid", "Reported readiness: ready",
            "Missing or unknown observations do not establish compatibility.",
            "Build: \(buildID), revision \(revision)", "Catalog snapshot: \(snapshot)"]
        let app = launch("report-size")
        defer { app.terminate() }
        for (index, width) in [375, 820].enumerated() {
            try assertRendered(app, id: "reported-pass-width-\(width)", index: index, total: 2, contains: expected)
            if index == 0 { next(app) }
        }
    }

    func testClaimGradesRequireTheirExistingInspectionAndIndependentSupportInputs() throws {
        let inputs = [
            ("not-inspected", "verified", "Unverified", "Source claim has not been inspected."),
            ("support-without-inspection", "verified", "Unverified", "Source claim has not been inspected."),
            ("inspected", "verified", "Source checked", "Inspected source: synthetic:claim"),
            ("independent", "unverified", "Independently verified", "Inspected source: synthetic:claim"),
            ("user-supplied", "user_supplied", "User supplied", "Source claim has not been inspected."),
            ("estimated", "estimated", "Estimated", "Source claim has not been inspected."),
            ("unavailable", "verified", "Unavailable", "Source claim is unavailable."),
        ]
        let app = launch("claims")
        defer { app.terminate() }
        for (index, input) in inputs.enumerated() {
            let (id, original, grade, source) = input
            let text = try assertRendered(app, id: id, index: index, total: inputs.count, contains: [
                "Evidence quality: \(grade)", "Original recorded status: \(original)", source,
                "Component: synthetic.component", "Version: 1.0.0", "Retained snapshot: snapshot.retained",
                "Facts remain pinned to this version."])
            if grade != "Independently verified" { XCTAssertFalse(text.contains("Evidence quality: Independently verified"), id) }
            if index + 1 < inputs.count { next(app) }
        }
    }

    func testCorrectionAndFreshnessNoticesPreserveRetainedIdentityAndRequireARecheck() throws {
        let common = ["Version: 1.0.0", "Retained snapshot: snapshot.retained", "Current-state facts as of 2024-01-02"]
        let inputs = [
            ("newer-release", ["A newer version is available. The retained selection has not changed."]),
            ("newer-snapshot", ["A newer snapshot is available. Review the evidence for this selection."]),
            ("correction", ["Evidence quality: Unverified", "Original recorded status: verified",
                            "Selected evidence changed. A recheck is required."]),
        ]
        let app = launch("notices")
        defer { app.terminate() }
        for (index, input) in inputs.enumerated() {
            let text = try assertRendered(app, id: input.0, index: index, total: inputs.count, contains: common + input.1)
            if input.0 == "correction" { XCTAssertFalse(text.contains("Evidence quality: Independently verified")) }
            if index + 1 < inputs.count { next(app) }
        }
    }

    func testCaptureDateLocaleChangesPreserveGregorianDayAndRetainedEvidence() throws {
        let inputs: [(String, String, [String])] = [
            ("date-us-honolulu", "2024-01-02", ["January 2, 2024"]),
            ("date-gb-kiritimati", "2024-01-02", ["2 January 2024"]),
            ("date-de-berlin", "2024-01-02", ["2. Januar 2024"]),
            ("date-ar-calendar", "2024-01-02", ["٢", "يناير", "٢٠٢٤"]),
            ("date-th-calendar", "2024-01-02", ["มกราคม", "2024"]),
            ("date-gregorian-switch", "1582-10-10", ["October 10, 1582"]),
            ("date-first-year", "0001-01-01", ["January 1, 1"]),
            ("date-leap-day", "2000-02-29", ["29 February 2000"]),
            ("date-last-year", "9999-12-31", ["December 31, 9999"]),
            ("date-locale-recovery", "2024-01-02", ["January 2, 2024"]),
        ]
        let app = launch("dates")
        defer { app.terminate() }
        for (index, input) in inputs.enumerated() {
            let correction = input.0 == "date-locale-recovery"
            let copy: [String]
            switch input.0 {
            case "date-de-berlin":
                copy = ["Erfassungsdatum (gregorianisch):", "Fakten zum aktuellen Zustand vom \(input.1)",
                    "Ursprünglich erfasster Status: verified", "Komponente: synthetic.component", "Version: 1.0.0",
                    "Beibehaltener Snapshot: snapshot.retained", "Geprüfte Quelle: synthetic:claim", "Belegqualität: Quelle geprüft"]
            case "date-ar-calendar":
                copy = ["تاريخ الالتقاط (ميلادي):", "وقائع الحالة الراهنة بتاريخ \(input.1)",
                    "الحالة الأصلية المسجلة: verified", "المكوّن: synthetic.component", "الإصدار: 1.0.0",
                    "اللقطة المحتفَظ بها: snapshot.retained", "المصدر المفحوص: synthetic:claim", "جودة الأدلة: تم فحص المصدر"]
            default:
                copy = ["Capture date (Gregorian):", "Current-state facts as of \(input.1)",
                    "Original recorded status: verified", "Component: synthetic.component", "Version: 1.0.0",
                    "Retained snapshot: snapshot.retained", "Inspected source: synthetic:claim",
                    "Evidence quality: \(correction ? "Unverified" : "Source checked")"]
            }
            let expected = copy + input.2
            let text = try assertRendered(app, id: input.0, index: index, total: inputs.count, contains: expected)
            let label = try renderedStaticText(app.staticTexts["claim-capture-date"], file: #filePath, line: #line)
                .joined(separator: "\n")
            for component in input.2 { XCTAssertTrue(label.contains(component), "\(input.0): \(label)") }
            XCTAssertFalse(text.contains("Evidence quality: Independently verified"))
            XCTAssertFalse(text.contains("Facts remain pinned to this version."))
            XCTAssertFalse(text.contains("Belegqualität: Unabhängig verifiziert"))
            XCTAssertFalse(text.contains("جودة الأدلة: تم التحقق بصورة مستقلة"))
            XCTAssertFalse(text.contains("Die Fakten bleiben an diese Version gebunden."))
            XCTAssertFalse(text.contains("تظل الوقائع مرتبطة بهذا الإصدار."))
            if input.0 == "date-th-calendar" { XCTAssertFalse(label.contains("2567")) }
            if correction {
                XCTAssertTrue(text.contains("Selected evidence changed. A recheck is required."))
            } else {
                XCTAssertFalse(text.contains("Selected evidence changed. A recheck is required."))
                XCTAssertFalse(text.contains("Die ausgewählten Belege haben sich geändert. Eine erneute Prüfung ist erforderlich."))
                XCTAssertFalse(text.contains("تغيرت الأدلة المحددة. يلزم إعادة التحقق."))
            }
            if index + 1 < inputs.count { next(app) }
        }
    }

    func testClaimCopyLocaleRTLAndRecoveryPreserveVerbatimEvidenceAndRecheck() throws {
        let en = ["Component: synthetic.*component*", "Version: 1.0.0",
            "Retained snapshot: snapshot.[retained](literal)", "Current-state facts as of 2024-01-02"]
        let de = ["Komponente: synthetic.*component*", "Version: 1.0.0",
            "Beibehaltener Snapshot: snapshot.[retained](literal)", "Fakten zum aktuellen Zustand vom 2024-01-02"]
        let ar = ["المكوّن: synthetic.*component*", "الإصدار: 1.0.0",
            "اللقطة المحتفَظ بها: snapshot.[retained](literal)", "وقائع الحالة الراهنة بتاريخ 2024-01-02"]
        let deRecheck = "Die ausgewählten Belege haben sich geändert. Eine erneute Prüfung ist erforderlich."
        let arRecheck = "تغيرت الأدلة المحددة. يلزم إعادة التحقق."
        let enRecheck = "Selected evidence changed. A recheck is required."
        let inputs: [(String, [String], [String])] = [
            ("copy-en", en + ["Evidence quality: Independently verified", "Original recorded status: verified"], ["Belegqualität:", "جودة الأدلة:"]),
            ("copy-de", de + ["Belegqualität: Unabhängig verifiziert", "Ursprünglich erfasster Status: verified"], ["Evidence quality:", "جودة الأدلة:"]),
            ("copy-ar", ar + ["جودة الأدلة: تم التحقق بصورة مستقلة", "الحالة الأصلية المسجلة: verified"], ["Evidence quality:", "Belegqualität:"]),
            ("copy-de-missing", de + ["Belegqualität: Nicht verifiziert", "Die Aussage der Quelle wurde noch nicht geprüft."], ["Unabhängig verifiziert", "Geprüfte Quelle:"]),
            ("copy-ar-unavailable", ar + ["جودة الأدلة: غير متاح", "الادعاء الوارد في المصدر غير متاح."], ["تم التحقق بصورة مستقلة", "المصدر المفحوص:"]),
            ("copy-de-user", de + ["Belegqualität: Vom Nutzer bereitgestellt", "Ursprünglich erfasster Status: user_supplied"], ["Unabhängig verifiziert", "Geprüfte Quelle:"]),
            ("copy-ar-estimated", ar + ["جودة الأدلة: تقديري", "الحالة الأصلية المسجلة: estimated", "لم يُفحص الادعاء الوارد في المصدر."], ["تم التحقق بصورة مستقلة", "المصدر المفحوص:"]),
            ("copy-de-checked", de + ["Belegqualität: Quelle geprüft", "Geprüfte Quelle: Source checked"], ["Unabhängig verifiziert", "Beleg für unabhängige Bestätigung:"]),
            ("copy-de-release", de + ["Belegqualität: Unabhängig verifiziert", "Eine neuere Version ist verfügbar. Die beibehaltene Auswahl wurde nicht geändert."], [deRecheck, arRecheck, enRecheck]),
            ("copy-ar-snapshot", ar + ["جودة الأدلة: تم التحقق بصورة مستقلة", "تتوفر لقطة أحدث. راجع الأدلة الخاصة بهذا الاختيار."], [deRecheck, arRecheck, enRecheck]),
            ("copy-de-correction", de + ["Belegqualität: Nicht verifiziert", deRecheck], ["Unabhängig verifiziert", arRecheck, enRecheck]),
            ("copy-ar-correction", ar + ["جودة الأدلة: غير متحقق منه", arRecheck], ["تم التحقق بصورة مستقلة", deRecheck, enRecheck]),
            ("copy-fr-fallback", en + ["Evidence quality: Unverified", enRecheck], ["Belegqualität:", "جودة الأدلة:", deRecheck, arRecheck]),
            ("copy-en-recovery", en + ["Evidence quality: Unverified", enRecheck], ["Belegqualität:", "جودة الأدلة:", deRecheck, arRecheck]),
        ]
        let app = launch("copy")
        defer { app.terminate() }
        for (index, input) in inputs.enumerated() {
            let text = try assertRendered(app, id: input.0, index: index, total: inputs.count, contains: input.1)
            for forbidden in input.2 { XCTAssertFalse(text.contains(forbidden), "\(input.0): \(text)") }
            if !["copy-de-missing", "copy-ar-unavailable", "copy-de-user", "copy-ar-estimated"].contains(input.0) {
                for value in ["Source checked", "receipt:**literal**", "method:%@"] {
                    XCTAssertTrue(text.contains(value), "The raw receipt value changed: \(input.0): \(value)")
                }
            }
            if ["copy-en", "copy-de", "copy-ar", "copy-fr-fallback", "copy-en-recovery"].contains(input.0) {
                XCTAssertTrue(text.contains("support:[literal]"))
                XCTAssertTrue(text.contains("acceptance:*literal*"))
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = "claim-copy-\(input.0)-large-text-final-viewport"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            if index + 1 < inputs.count { next(app) }
        }
    }

    func testFindingParticipantOpensItsExactCurrentSettingAndStaleResultsOfferNoLink() throws {
        let common = ["Reported ruleset: rules.explanation.reported-action", "Reported ruleset version: 2.3.4-draft.1",
            "rule.explanation.reported-action", "Reported rule outcome: fail", "Severity: warning",
            "Needs attention: a corrective step is needed before relying on this build.",
            "Synthetic finding: inspect the recorded inputs for reported-action.",
            "Reported participant selection 1: sel_z_limit", "Reported participant selection 2: sel_a_model",
            "Findings that need a corrective step or missing input: 1 of 1", "No setting has been opened."]
        let unresolved = "Reported participant selection 2 is not a setting in the current build. No setting link is offered."
        let withheld = "Setting links are withheld: this report is for build build.explanation.fixture revision 7, but the current build is build.explanation.fixture revision 8. Run a new check before changing a setting."
        let app = launch("finding-navigation")
        defer { app.terminate() }

        let current = try assertRendered(app, id: "navigation-current", index: 0, total: 2, contains: common + [
            "Setting links open the current build's settings. Opening a setting does not change it.", unresolved])
        XCTAssertFalse(current.contains("Setting links are withheld"))
        XCTAssertFalse(current.contains("Reported rule outcome: pass"))
        let open = app.buttons["finding-0-participant-1-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "The current participant must offer a setting link.")
        XCTAssertTrue([open.label, open.title].contains("Open setting: Context limit"),
                      "label: \(open.label); title: \(open.title)")
        XCTAssertFalse(app.buttons["finding-0-participant-2-open"].exists,
                       "A participant that is not a current setting must not offer a link.")
        reveal(open, in: app)
        #if os(macOS)
        open.click()
        #else
        open.tap()
        #endif
        let opened = app.staticTexts["evidence-harness-opened-setting"]
        let expected = "Opened setting: Context limit (sel_z_limit), build build.explanation.fixture revision 7"
        #if os(macOS)
        let moved = expectation(for: NSPredicate(format: "value == %@", expected), evaluatedWith: opened)
        #else
        let moved = expectation(for: NSPredicate(format: "label == %@", expected), evaluatedWith: opened)
        #endif
        wait(for: [moved], timeout: 10)

        next(app)
        let stale = try assertRendered(app, id: "navigation-newer-revision", index: 1, total: 2, contains: common + [withheld])
        XCTAssertFalse(stale.contains(unresolved))
        XCTAssertFalse(stale.contains("Setting links open the current build's settings."))
        XCTAssertFalse(app.buttons["finding-0-participant-1-open"].exists, "A result for another revision must not offer links.")
        XCTAssertFalse(app.buttons["finding-0-participant-2-open"].exists, "A result for another revision must not offer links.")
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let report = app.scrollViews.matching(identifier: "evaluation-report").firstMatch
        for _ in 0..<8 where !element.isHittable {
            #if os(macOS)
            report.scroll(byDeltaX: 0, deltaY: 300)
            #else
            report.swipeDown(velocity: .slow)
            #endif
        }
        XCTAssertTrue(element.isHittable, "The setting link must be reachable.")
    }

    private func next(_ app: XCUIApplication) {
        let button = app.buttons["evidence-harness-next"]
        XCTAssertTrue(button.isEnabled)
        #if os(macOS)
        button.click()
        #else
        button.tap()
        #endif
    }

    @discardableResult
    private func assertRendered(_ app: XCUIApplication, id: String, index: Int, total: Int,
                                contains expected: [String], file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let current = app.staticTexts["evidence-harness-case"]
        #if os(macOS)
        let ready = expectation(for: NSPredicate(format: "value == %@", id), evaluatedWith: current)
        #else
        let ready = expectation(for: NSPredicate(format: "label == %@", id), evaluatedWith: current)
        #endif
        wait(for: [ready], timeout: 10)
        let position = app.staticTexts["evidence-harness-position"]
        #if os(macOS)
        let rawPosition = position.value
        let positionText = try XCTUnwrap(rawPosition as? String,
            "The native case position must have a String value; actual: \(String(describing: rawPosition))", file: file, line: line)
        #else
        let positionText = position.label
        #endif
        XCTAssertEqual(positionText, "Case \(index + 1) of \(total)", file: file, line: line)
        let content = app.descendants(matching: .any).matching(identifier: "evidence-harness-content").firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 10), file: file, line: line)
        var labels = Set<String>()
        var previous = Set<String>()
        var unchanged = 0
        var settled = false
        // Read the real application's static-text elements. Scroll to materialize
        // lazy/offscreen report content; no expected text is sent to the host.
        // The pass bound covers the full report at the 375-point iPhone width,
        // which also lists each finding's attention line and link availability.
        for pass in 0..<24 {
            let currentLabels = Set(try content.descendants(matching: .staticText).allElementsBoundByIndex.flatMap {
                try renderedStaticText($0, file: file, line: line)
            })
            // Record what each pass saw so a scan that does not settle shows why.
            print("evidence-scan \(id) pass \(pass): \(currentLabels.sorted())")
            labels.formUnion(currentLabels)
            unchanged = currentLabels == previous ? unchanged + 1 : 0
            previous = currentLabels
            let text = labels.sorted().joined(separator: "\n")
            // Continue after finding the positive labels so later materialized
            // text also participates in the negative outcome/grade assertions.
            if !text.isEmpty && expected.allSatisfy({ text.contains($0) }) && unchanged >= 2 {
                settled = true
                break
            }
            #if os(macOS)
            // The report's vertical viewport can cover the harness's horizontal
            // viewport. Keep collecting all content, but scroll the owning view.
            let reports = content.scrollViews.matching(identifier: "evaluation-report")
            let reportCount = reports.count
            XCTAssertLessThanOrEqual(reportCount, 1,
                "The native fixture must expose at most one evaluation-report scroll view.", file: file, line: line)
            let scrollTarget = reportCount == 1 ? reports.element : content
            scrollTarget.scroll(byDeltaX: 0, deltaY: -450)
            #else
            content.swipeUp(velocity: .slow)
            #endif
        }
        let text = labels.sorted().joined(separator: "\n")
        XCTAssertTrue(settled, "The bounded native content scan did not settle: \(id)", file: file, line: line)
        XCTAssertFalse(text.isEmpty, "No actual native accessibility text was rendered: \(id)", file: file, line: line)
        for value in expected {
            XCTAssertTrue(text.contains(value), "\(id): missing \(value); actual native text: \(text)", file: file, line: line)
        }
        return text
    }

    private func renderedStaticText(_ element: XCUIElement, file: StaticString, line: UInt) throws -> [String] {
        #if os(macOS)
        // Actual AppKit snapshots expose body strings as values and some
        // headings as labels. Preserve both observations for all assertions.
        let label = element.label
        let rawValue = element.value
        var strings = label.isEmpty ? [] : [label]
        if let rawValue {
            let value = try XCTUnwrap(rawValue as? String,
                "Static text \(element.identifier) has a non-String value (\(type(of: rawValue))); label: \(label); value: \(rawValue)",
                file: file, line: line)
            if !value.isEmpty { strings.append(value) }
        }
        _ = try XCTUnwrap(strings.first,
            "Static text \(element.identifier) has no usable label or String value; label: \(label); value: \(String(describing: rawValue))",
            file: file, line: line)
        return strings
        #else
        return [element.label]
        #endif
    }
}
