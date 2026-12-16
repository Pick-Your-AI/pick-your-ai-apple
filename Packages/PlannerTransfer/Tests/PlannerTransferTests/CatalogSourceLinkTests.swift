import Foundation
import XCTest
@testable import PlannerTransfer

final class CatalogSourceLinkTests: XCTestCase {
    private func allowlist() throws -> CatalogSourceHostAllowlist {
        try CatalogSourceHostAllowlist(hosts: ["docs.example.org", "docs.example.org"])
    }

    func testAllowlistAcceptsOnlyExactLowercaseDNSNames() throws {
        XCTAssertEqual(try allowlist().hosts, ["docs.example.org"])
        XCTAssertTrue(CatalogSourceHostAllowlist.empty.hosts.isEmpty)
        for invalid in ["Docs.example.org", "*.example.org", "127.0.0.1", "example", "example.org.",
                        "ex_ample.org", "-a.example.org", "a-.example.org", "example.org:443", "", "a..org",
                        "xn--bcher-kva.example.org\u{0}", "bücher.example.org", "[::1]"] {
            XCTAssertThrowsError(try CatalogSourceHostAllowlist(hosts: [invalid]), invalid)
        }
        XCTAssertNoThrow(try CatalogSourceHostAllowlist(hosts: ["xn--bcher-kva.example.org", "a1.b-2.example"]))
    }

    func testOnlyAnApprovedHTTPSHostIsEligibleAndItIsShownInFull() throws {
        let address = "https://docs.example.org/specs/fixture?v=1#memory"
        guard case .eligible(let destination) = CatalogSourceLinkPolicy.assess(address, allowlist: try allowlist()) else {
            return XCTFail("approved https source must be eligible")
        }
        XCTAssertEqual(destination.host, "docs.example.org")
        XCTAssertEqual(destination.displayURL, address)
        XCTAssertEqual(destination.url.absoluteString, address)
        XCTAssertEqual(CatalogSourceLinkPolicy.assess("https://docs.example.org", allowlist: try allowlist()),
                       .eligible(CatalogSourceDestination(url: URL(string: "https://docs.example.org")!,
                                                          host: "docs.example.org", displayURL: "https://docs.example.org")))
    }

    func testUnsafeOrUnapprovedSourcesAreRejectedWithAReason() throws {
        let cases: [(String?, CatalogSourceLinkRejection)] = [
            (nil, .missing),
            ("", .missing),
            ("javascript:alert(1)", .notHTTPS),
            ("http://docs.example.org/spec", .notHTTPS),
            ("HTTPS://docs.example.org/spec", .notHTTPS),
            ("file:///etc/passwd", .notHTTPS),
            ("data:text/html,hi", .notHTTPS),
            ("//docs.example.org/spec", .notHTTPS),
            ("https://user@docs.example.org/spec", .containsUserInfo),
            ("https://docs.example.org@evil.example/spec", .containsUserInfo),
            ("https://docs.example.org%2F@evil.example", .containsUserInfo),
            ("https://docs.example.org:8443/spec", .explicitPort),
            ("https://docs.example.org:443/spec", .explicitPort),
            ("https://[::1]/spec", .explicitPort),
            ("https://127.0.0.1/spec", .hostNotDNSName),
            ("https://DOCS.example.org/spec", .hostNotDNSName),
            ("https://docs.example.org./spec", .hostNotDNSName),
            ("https:///spec", .hostNotDNSName),
            ("https://docs%2Eexample.org/spec", .hostNotDNSName),
            ("https://docs.example.org.evil.example/spec", .hostNotApproved),
            ("https://evil.example#@docs.example.org", .hostNotApproved),
            ("https://evil.example?docs.example.org", .hostNotApproved),
            ("https://sub.docs.example.org/spec", .hostNotApproved),
            ("https://docs.example.org\\@evil.example/", .disallowedCharacters),
            ("https://docs.example.org/a b", .disallowedCharacters),
            ("https://d\u{043E}cs.example.org/spec", .disallowedCharacters),
            ("https://docs.example.org/\u{202E}gpj.exe", .disallowedCharacters),
            ("https://docs.example.org/\n", .disallowedCharacters),
            ("https://docs.example.org/" + String(repeating: "a", count: 2_100), .tooLong)
        ]
        for (address, reason) in cases {
            XCTAssertEqual(CatalogSourceLinkPolicy.assess(address, allowlist: try allowlist()), .rejected(reason),
                           address ?? "nil")
        }
        // The fictional preview approves no hosts, so even a well-formed address is not opened.
        XCTAssertEqual(CatalogSourceLinkPolicy.assess("https://docs.example.org/spec", allowlist: .empty),
                       .rejected(.hostNotApproved))
    }

    private func details(sources: [String?]) throws -> CatalogItemDetails {
        try CatalogItemDetails(item: CatalogDetailFixtures.item(.model) { value in
            value["provenance"] = .array(sources.map { source in
                var record: [String: JSONValue] = ["checked_at": .string("2026-10-16T09:00:00Z"),
                                                   "verification_status": .string("user_supplied")]
                if let source { record["source_uri"] = .string(source) }
                return .object(record)
            })
        })
    }

    func testNavigationGateReleasesAnEligibleReviewExactlyOnce() async throws {
        let gate = CatalogSourceNavigationGate(allowlist: try allowlist())
        let shown = try details(sources: ["https://docs.example.org/model", "http://docs.example.org/model", nil])

        let reviewResult = await gate.review(shown, sourceIndex: 0)
        let review = try XCTUnwrap(reviewResult)
        XCTAssertEqual(review.itemID, shown.item.id)
        XCTAssertEqual(review.itemVersion, shown.item.version)
        let opened = await gate.authorizeOpen(review.id)
        XCTAssertEqual(opened?.displayURL, "https://docs.example.org/model")
        let duplicate = await gate.authorizeOpen(review.id)
        XCTAssertNil(duplicate, "a review opens at most once")

        // A newer review replaces the earlier one; the earlier id is dead.
        let firstResult = await gate.review(shown, sourceIndex: 0)
        let first = try XCTUnwrap(firstResult)
        let secondResult = await gate.review(shown, sourceIndex: 0)
        let second = try XCTUnwrap(secondResult)
        let stale = await gate.authorizeOpen(first.id)
        XCTAssertNil(stale)
        let current = await gate.authorizeOpen(second.id)
        XCTAssertNotNil(current)

        // Dismissing the details cancels the pending review.
        let dismissedResult = await gate.review(shown, sourceIndex: 0)
        let dismissed = try XCTUnwrap(dismissedResult)
        await gate.cancel()
        let afterCancel = await gate.authorizeOpen(dismissed.id)
        XCTAssertNil(afterCancel)
    }

    func testNavigationGateNeverReleasesRejectedOrMissingSources() async throws {
        let gate = CatalogSourceNavigationGate(allowlist: try allowlist())
        let shown = try details(sources: ["https://docs.example.org/model", "http://docs.example.org/model", nil])

        let insecureResult = await gate.review(shown, sourceIndex: 1)
        let insecure = try XCTUnwrap(insecureResult)
        XCTAssertEqual(insecure.assessment, .rejected(.notHTTPS))
        let insecureOpen = await gate.authorizeOpen(insecure.id)
        XCTAssertNil(insecureOpen)

        let missingResult = await gate.review(shown, sourceIndex: 2)
        let missing = try XCTUnwrap(missingResult)
        XCTAssertEqual(missing.assessment, .rejected(.missing))
        let missingOpen = await gate.authorizeOpen(missing.id)
        XCTAssertNil(missingOpen)

        // An index outside the record clears any pending review.
        let pendingResult = await gate.review(shown, sourceIndex: 0)
        let pending = try XCTUnwrap(pendingResult)
        let outOfRange = await gate.review(shown, sourceIndex: 3)
        XCTAssertNil(outOfRange)
        let afterOutOfRange = await gate.authorizeOpen(pending.id)
        XCTAssertNil(afterOutOfRange)

        // An unknown id never opens anything.
        let unknown = await gate.authorizeOpen(UUID())
        XCTAssertNil(unknown)
    }
}
