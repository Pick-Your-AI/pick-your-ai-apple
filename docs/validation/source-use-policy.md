# Source-use gate: implementation evidence and remaining acceptance

This is bounded engineering evidence for [Apple #38](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/38)
and [Apple #40](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/40), refreshed with full live bodies/comments on
2026-10-18. It is not a production source-use matrix or an accepted production-promotion record.

## Consumed authority

- [Research #60 rights table](https://github.com/Pick-Your-AI/pick-your-ai-research/blob/92111483b8d52b1b05152391b2d73e9f59ca2fba/research/market/rights-validation.md): terms checked 2026-10-16; source/use decisions and conditions remain separate from approval to ingest or publish.
- [Research #60 model-metadata receiving receipt](https://github.com/Pick-Your-AI/pick-your-ai-research/issues/60#issuecomment-6242698806): accepted with constraints; compilation rights do not cover upstream measurements, weights or cards; no collection authorization inferred.
- [Research #41 accepted T4 receipt](https://github.com/Pick-Your-AI/pick-your-ai-research/issues/41#issuecomment-6242626857): sources without a row default to no automated retrieval, commercial display or redistribution.

No real-source permissions or legal grants are encoded. The implementation consumes an exact decision supplied by trusted intake. It cannot resolve terms, judge legal scope, authenticate a reviewer, or establish that an approval reference exists. A syntactically nonempty reference is not proof of approval. Intake must supply authentic, current, complete decisions and revocations and compute the claim fingerprint from the actual source-derived value. The field-level scope and operation must represent the actual usage, including relevant upstream rights.

## Behavior and tests

`SourceUseRequest` binds source ID, claim ID, source version, snapshot ID, lowercase SHA-256 claim fingerprint, operation, scope and material kind. Operations are Apple display, offline cache, export and automated retrieval; none implies another. A row binds record reference, immutable 40-character revision, row identity, terms reference and checked date. No TTL is invented.

Production authorization requires one matching permitted rights decision, an explicit conditions-satisfied receipt, and one matching accepted production-promotion receipt tied to the exact rights row. Missing, unknown, denied, revoked, incomplete and conflicting inputs deny. Revocation wins over an allowed/accepted duplicate regardless of order. Changed rows need a new exact promotion. A successful result returns the request, dated row and both receipt references for traceability.

Known frozen synthetic catalog identifiers and the exact `2026.10-demo` component version are excluded even when a caller labels them production and supplies apparently accepted receipts. The exact frozen demo pricebook identities are excluded the same way: snapshot `prices.fixture.1` and its two illustrative rate claims `rate.compute_profile.fixture` and `rate.storage.fixture`, so demo prices cannot be promoted as researched prices. These exact identifiers come from the unchanged frozen `contracts/v1/examples/catalog.json` and `contracts/v1/examples/pricebook.json` (the Core test fixture, SHA-256 `716a848822fc2b182d226c597f7e50f4b00a0fe01ba5c03879e858ca6f0c9b46`); no reserved namespace or wildcard is invented. This also contributes a bounded negative case for [Apple #31](https://github.com/Pick-Your-AI/pick-your-ai-apple/issues/31), without implementing the complete synthetic/offline app experience.

Synthetic requests return a distinct `syntheticOnly` result, never production authorization. This assumes intake truthfully labels material: calling real source content synthetic cannot grant rights. The production path must handle only `authorized`; the library does not activate data or fetch it. Conditions include notices, attribution, estimate labels and product-scope restrictions; their actual satisfaction remains a receiving-review responsibility.

`SourceUsePolicyTests` covers fifteen tests: exact receipt/audit trace; public URL without rights and research without promotion; all identity/scope dimensions; byte-distinct Unicode request/row identities and exact-receipt recovery; exact audit receipt-reference equality; display/cache/export/retrieval separation; unknown/denied/revoked rights; unmet conditions and pending/rejected/revoked promotions; changed dated rows and recovery; conflict/revocation order; synthetic isolation and known-fixture relabel rejection; demo pricebook identities read from the pinned fixture bytes, rejected as production rate or snapshot claims and kept usable only as synthetic preview; malformed identities, digests and Gregorian dates. Every scenario is synthetic.

Reproduce with the selected Swift toolchain:

```sh
swift test --package-path Packages/PlannerCore
```

### Exact Unicode receipt identities

Swift's [String equality](https://developer.apple.com/documentation/swift/string)
treats canonically equivalent Unicode spellings as equal. Opaque source and
rights-row identities require the original UTF-8 bytes instead. For example,
`source.caf\u{00e9}` and `source.cafe\u{0301}` display alike but must not share a
receipt merely because Swift's text comparison considers them equivalent.
The request and row value types compare every textual field by its exact UTF-8
sequence and hash those same length-delimited bytes. No input is normalized or
rewritten. Each spelling can still receive its own exact, independently supplied
approval. Dates, digest syntax, operation separation and all denial precedence
remain unchanged.

The two new regressions cover all five free-form request identities and all
three free-form row fields, in both encoding directions. A mismatched rights
decision or promotion denies; supplying the exact matching receipt recovers and
retains the audit references. Set membership retains both identities and
deduplicates an independently reconstructed exact copy.

On accepted source `cd098e8e19f5e4a1d90112379bc8ca089d81ec93`, the new tests
reproduced **58 assertion failures in the two new methods** while all eleven
existing policy methods passed. With the equality/hash correction, the full
PlannerCore package passed **94 tests, zero failures and zero skips**, including
all thirteen policy methods, under Linux Swift 6.0.3. These were actual serial
`swift test --jobs 1` runs with writable task-local compiler/package caches. The
initial default-cache invocation was blocked by its read-only user cache; an
initial parallel compiler invocation crashed before test execution. Neither
failed setup is a test receipt. The successful serial baseline and corrected
results are retained separately.

This is portable policy execution on synthetic receipts. The selected Xcode
toolchain, native simulator checks and current-main receiving review remain
required before delivery. It does not supply actual rights, verify a receipt's
authenticity or complete the integrated source-use criteria below.

### Audit receipt-reference regression — 2026-10-19

`SourceUseAudit` also compares its conditions and promotion receipt references
by exact UTF-8 bytes. Its prior synthesized equality could treat two audits as
equal when either reference changed between canonically equivalent spellings.
The enclosing `SourceUseAssessment.authorized` comparison inherited that result.
Request and rights-row matching already used exact byte identity.

The added test creates audits through the real policy with synthetic, separately
supplied conditions and promotion receipts. It changes each reference in both
Unicode encoding directions, checks both audit and assessment inequality,
retains the exact request/dated row/reference bytes, and confirms that an
independently reconstructed exact copy remains equal.

Against unchanged production at `a3365dac377263aa2595f5d210c0918f1e29b5ab`,
this test failed with **8 assertions**. After the equality correction, the complete
PlannerCore package passed **140 tests, zero failures**, including all **14**
source-use policy methods, on Linux Swift **6.1.2** with task-local caches and
`--jobs 1`. The observed package summary was 6.95 seconds. The existing
`swift test --package-path Packages/PlannerCore` command above reproduces the
suite with the selected toolchain.

This is equality coverage for returned provenance. Authorization decisions,
receipt authenticity, rights intake and production activation retain their
existing boundaries. Current macOS/iOS workflow execution and receiving review
remain required; this local regression supplies no real-source or device receipt.

## Criterion disposition

| Issue criterion | Implemented evidence | Remaining acceptance |
| --- | --- | --- |
| #38 Every displayed production field has an applicable source-use decision | Exact field/claim request and fail-closed receipt gate | No real field inventory, production display path or approved real snapshot is integrated |
| #38 Trace display, offline cache and export uses to exact dated rights rows; exclude unknown/revoked even with public URL | Operation-specific matching, row audit, unknown/revoked/public-URL negative tests | Apply to every actual data surface, durable cache and export; verify notices and accepted real source scope |
| #38 Apple source-use matrix linked to #41/#60 with criterion results and receiving disposition | Canonical inputs and engineering tests linked here | Actual source-use matrix and source-rights/evidence/publication plus Apple consumer acceptance remain pending |
| #40 Research merge alone cannot activate production data | Rights decision without a separate exact promotion denies | Activation pipeline integration and real recorded approvals remain pending |
| #40 Merged proposal without promotion must not activate until precise source claims/use rights approved | Exact claim, version, hash, scope, operation and dated row must match separate production approval | No real proposal is promoted; no approval authority is asserted by these test fixtures |
| #40 Acceptance record for Apple production-promotion data slice | Engineering evidence and limitations recorded here | Receiving review, actual promotion acceptance record and supported launch-slice evidence remain pending |

The required integrated replay of an approved real snapshot, malformed/retracted snapshot and unavailable historical release is **unverified**. Atomic activation, preservation of the last valid state, revocation propagation to historical/shared views, durable cache handling and receipt authenticity are not implemented by this synchronous policy. Linux tests establish portable domain behavior only; native build, simulator execution, physical-device behavior and production acceptance remain separate. Neither issue should close from this slice alone.
