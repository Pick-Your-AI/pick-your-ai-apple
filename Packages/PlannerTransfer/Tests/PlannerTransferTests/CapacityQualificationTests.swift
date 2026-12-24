import Foundation
import PlannerCore
import XCTest
@testable import PlannerTransfer

/// Capacity qualification rejection and explanation tests for #73. Every input is
/// a synthetic frozen-v1 fixture; no figure here is a vendor or measured value.
final class CapacityQualificationTests: XCTestCase {
    private typealias Mutation = (path: [String], value: JSONValue?)
    private let requiredMetric = CapacityQualification.requiredMetric
    private let perDeviceMetric = CapacityQualification.perDeviceMetric
    private let tupleIDs: [JSONValue] = [
        .string("sel_model"), .string("sel_context_policy"),
        .string("sel_inference_engine"), .string("sel_accelerator"),
    ]

    private func fixture(_ name: String) throws -> JSONValue {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        var parser = try JSONParser(Data(contentsOf: url))
        return try parser.parse()
    }

    private func replacing(_ value: JSONValue, path: ArraySlice<String>,
                           with replacement: JSONValue?) throws -> JSONValue {
        guard let key = path.first else { return try XCTUnwrap(replacement) }
        if var object = value.object {
            if path.count == 1 { object[key] = replacement }
            else { object[key] = try replacing(XCTUnwrap(object[key]), path: path.dropFirst(), with: replacement) }
            return .object(object)
        }
        var array = try XCTUnwrap(value.array)
        let index = try XCTUnwrap(Int(key))
        if index == array.count, path.count == 1 { array.append(try XCTUnwrap(replacement)); return .array(array) }
        guard array.indices.contains(index) else { throw TransferError.malformed }
        if path.count == 1, replacement == nil { array.remove(at: index); return .array(array) }
        array[index] = try replacing(array[index], path: path.dropFirst(), with: replacement)
        return .array(array)
    }

    private func modified(_ value: JSONValue, _ changes: [Mutation]) throws -> JSONValue {
        try changes.reduce(value) { try replacing($0, path: $1.path[...], with: $1.value) }
    }

    private func input(_ name: String, _ changes: [Mutation]) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(modified(fixture(name), changes))
    }

    private func index(in fixtureName: String, array key: String, id: String) throws -> String {
        let values = try XCTUnwrap(fixture(fixtureName).object?[key]?.array)
        return String(try XCTUnwrap(values.firstIndex { $0.object?["id"]?.string == id }))
    }

    private func selection(_ id: String, _ path: [String], _ value: JSONValue?) throws -> Mutation {
        (["selections", try index(in: "build", array: "selections", id: id)] + path, value)
    }

    private func catalogItem(_ id: String, _ path: [String], _ value: JSONValue?) throws -> Mutation {
        (["items", try index(in: "catalog", array: "items", id: id)] + path, value)
    }

    private func row(metric: String, value: String, ids: [JSONValue]? = nil,
                     unit: String = "gb", confidence: String = "estimated") -> JSONValue {
        .object([
            "metric": .string(metric), "value": .string(value), "unit": .string(unit),
            "estimator_id": .string("fixture.estimator"), "estimator_version": .string("0.0-fixture"),
            "confidence": .string(confidence),
            "assumptions": .array([.string("Synthetic capacity row for qualification tests only.")]),
            "selection_ids": .array(ids ?? tupleIDs),
        ])
    }

    private func rows(_ values: [JSONValue]) -> Mutation { (["estimates"], .array(values)) }

    private func policy(_ labels: Set<String> = ["estimated"]) throws -> CapacityConfidencePolicy {
        try CapacityConfidencePolicy(acceptedConfidences: labels)
    }

    private func qualify(build: [Mutation] = [], estimate: [Mutation] = [], catalog: [Mutation] = [],
                         policy chosen: CapacityConfidencePolicy? = nil) throws -> CapacityQualification {
        try CapacityQualification.qualify(
            build: BuildTransfer.snapshot(fromDraftJSON: input("build", build)),
            estimate: ResourceEstimate.decode(input("resource-estimate", estimate)),
            catalog: CatalogSnapshot.decode(input("catalog", catalog)),
            policy: chosen ?? policy())
    }

    // MARK: Explanation of a qualified verdict

    func testQualifiedTupleEstimateFitsAndExplainsPoolContextConcurrencyAndBounds() throws {
        let result = try qualify()
        XCTAssertEqual(result.verdict, .fits)
        XCTAssertEqual(result.unknownReasons, [])
        XCTAssertEqual(result.tuple, CapacityConfigurationTuple(
            modelSelectionID: "sel_model", contextPolicySelectionID: "sel_context_policy",
            inferenceEngineSelectionID: "sel_inference_engine", acceleratorSelectionID: "sel_accelerator"))
        let pool = try XCTUnwrap(result.pool)
        XCTAssertEqual(pool.acceleratorItemID, "cat.accelerator.fixture")
        XCTAssertEqual(pool.acceleratorItemVersion, "2026.10-demo")
        XCTAssertEqual(pool.perDeviceGB, try ContractDecimal("24"))
        XCTAssertEqual(pool.deviceCount, 1)
        XCTAssertEqual(pool.totalGB, try ContractDecimal("24"))
        let conditions = try XCTUnwrap(result.conditions)
        XCTAssertEqual(conditions.requestedContextTokens, "4096")
        XCTAssertEqual(conditions.reservedOutputTokens, "512")
        XCTAssertEqual(conditions.maxConcurrency, "2")
        XCTAssertEqual(conditions.workloadConcurrency, "2")
        XCTAssertEqual(conditions.maxBatchTokens, "4096")
        XCTAssertEqual(conditions.modelPrecision, "fp16")
        XCTAssertEqual(conditions.tensorParallelSize, "1")
        XCTAssertEqual(result.bounds.map(\.kind), [.required, .perDevicePeak])
        XCTAssertEqual(result.bounds.map(\.upperEstimateGB), [try ContractDecimal("20.0"), try ContractDecimal("20.0")])
        XCTAssertEqual(result.bounds.map(\.limitGB), [try ContractDecimal("24"), try ContractDecimal("24")])
        XCTAssertTrue(result.bounds.allSatisfy(\.withinLimit))
        XCTAssertTrue(result.rows.allSatisfy(\.isQualified))
        XCTAssertEqual(result.rows.map(\.position), [0, 1])
        // The weights-only catalog figure is shown but never counted.
        XCTAssertEqual(result.weightsOnlyReferenceGB, "12")
        XCTAssertEqual(result.cautions, [.estimatesNotMeasurements, .confidenceLabelsNotVerified,
                                         .weightsOnlyReferenceNotUsed])
        XCTAssertEqual(result.buildID, "build.fixture.1")
        XCTAssertEqual(result.buildRevision, "1")
        XCTAssertEqual(result.estimateID, "resources.fixture.1")
        XCTAssertEqual(result.generatedAt, "2026-10-16T09:00:00Z")
    }

    // MARK: Weights-only evidence

    func testWeightsOnlyEvidenceWithoutContextBindingRefusesAVerdict() throws {
        let weightsOnly = [JSONValue.string("sel_model"), .string("sel_inference_engine"), .string("sel_accelerator")]
        let result = try qualify(estimate: [rows([
            row(metric: requiredMetric, value: "12.0", ids: weightsOnly),
            row(metric: perDeviceMetric, value: "12.0", ids: weightsOnly),
        ])])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.noQualifiedRequiredEstimate])
        XCTAssertEqual(result.rows.map(\.rejections), [[.weightsOnly], [.weightsOnly]])
        XCTAssertEqual(result.bounds, [])
        XCTAssertTrue(result.cautions.contains(.rejectedRowsIgnored))
    }

    func testModelOnlyRowIsRejectedForEveryMissingBinding() throws {
        let result = try qualify(estimate: [rows([row(metric: requiredMetric, value: "1", ids: [.string("sel_model")])])])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.rows.first?.rejections, [.weightsOnly, .runtimeNotBound, .acceleratorNotBound])
    }

    func testCatalogWeightsFigureNeverSubstitutesForAMissingEstimate() throws {
        // Only a per-device row remains; the catalog's 12 GB weights figure fits
        // easily, but it is never treated as the required-memory estimate.
        let result = try qualify(estimate: [rows([row(metric: perDeviceMetric, value: "20.0")])])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.noQualifiedRequiredEstimate])
        XCTAssertEqual(result.weightsOnlyReferenceGB, "12")
        XCTAssertEqual(result.bounds.map(\.kind), [.perDevicePeak])
    }

    // MARK: Wrong runtime and other mismatched bindings

    func testEstimateForAnotherRuntimeRefusesAVerdict() throws {
        let original = try XCTUnwrap(fixture("build").object?["selections"]?.array)
        var alternate = try XCTUnwrap(original.first { $0.object?["id"]?.string == "sel_inference_engine" }?.object)
        alternate["id"] = .string("sel_inference_engine_alt")
        alternate["enabled"] = .bool(false)
        let wrongRuntime = [JSONValue.string("sel_model"), .string("sel_context_policy"),
                            .string("sel_inference_engine_alt"), .string("sel_accelerator")]
        let result = try qualify(
            build: [(["selections", String(original.count)], .object(alternate))],
            estimate: [rows([row(metric: requiredMetric, value: "20.0", ids: wrongRuntime),
                             row(metric: perDeviceMetric, value: "20.0", ids: wrongRuntime)])])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.rows.map(\.rejections), [[.wrongRuntime], [.wrongRuntime]])
        XCTAssertEqual(result.unknownReasons, [.noQualifiedRequiredEstimate])
    }

    func testRowNamingBothRuntimesIsStillWrong() throws {
        let original = try XCTUnwrap(fixture("build").object?["selections"]?.array)
        var alternate = try XCTUnwrap(original.first { $0.object?["id"]?.string == "sel_inference_engine" }?.object)
        alternate["id"] = .string("sel_inference_engine_alt")
        alternate["enabled"] = .bool(false)
        let both = tupleIDs + [.string("sel_inference_engine_alt")]
        let result = try qualify(build: [(["selections", String(original.count)], .object(alternate))],
                                 estimate: [rows([row(metric: requiredMetric, value: "20.0", ids: both)])])
        XCTAssertEqual(result.rows.first?.rejections, [.wrongRuntime])
        XCTAssertEqual(result.verdict, .unknown)
    }

    func testTwoEnabledRuntimesMakeTheConfigurationAmbiguous() throws {
        let original = try XCTUnwrap(fixture("build").object?["selections"]?.array)
        var second = try XCTUnwrap(original.first { $0.object?["id"]?.string == "sel_inference_engine" }?.object)
        second["id"] = .string("sel_inference_engine_alt")
        let result = try qualify(build: [(["selections", String(original.count)], .object(second))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.ambiguousConfiguration])
        XCTAssertNil(result.tuple)
        XCTAssertEqual(result.bounds, [])
    }

    func testTwoEnabledSelectionsOfAnyTupleKindMakeTheConfigurationAmbiguous() throws {
        let original = try XCTUnwrap(fixture("build").object?["selections"]?.array)
        for id in ["sel_model", "sel_context_policy", "sel_accelerator"] {
            var second = try XCTUnwrap(original.first { $0.object?["id"]?.string == id }?.object)
            second["id"] = .string(id + "_alt")
            let result = try qualify(build: [(["selections", String(original.count)], .object(second))])
            XCTAssertEqual(result.verdict, .unknown, id)
            // With two accelerators there is also no single pool to measure against.
            let expected: [CapacityUnknownReason] = id == "sel_accelerator"
                ? [.ambiguousConfiguration, .memoryPoolUnknown] : [.ambiguousConfiguration]
            XCTAssertEqual(result.unknownReasons, expected, id)
            XCTAssertNil(result.tuple, id)
            XCTAssertNil(result.conditions, id)
            XCTAssertEqual(result.bounds, [], id)
            XCTAssertTrue(result.rows.allSatisfy { $0.rejections == [.configurationUnresolved] }, id)
        }
    }

    func testDisabledOrApiServedDuplicatesDoNotMakeTheTupleAmbiguous() throws {
        let original = try XCTUnwrap(fixture("build").object?["selections"]?.array)
        var apiModel = try XCTUnwrap(original.first { $0.object?["id"]?.string == "sel_model" }?.object)
        apiModel["id"] = .string("sel_model_api")
        apiModel["settings"] = .object(["serving_mode": .string("api")])
        var disabledAccelerator = try XCTUnwrap(original.first { $0.object?["id"]?.string == "sel_accelerator" }?.object)
        disabledAccelerator["id"] = .string("sel_accelerator_spare")
        disabledAccelerator["enabled"] = .bool(false)
        let result = try qualify(build: [
            (["selections", String(original.count)], .object(apiModel)),
            (["selections", String(original.count + 1)], .object(disabledAccelerator)),
        ])
        XCTAssertEqual(result.verdict, .fits)
        XCTAssertEqual(result.tuple?.modelSelectionID, "sel_model")
        XCTAssertEqual(result.tuple?.acceleratorSelectionID, "sel_accelerator")
    }

    func testMetricUnitAndValueMismatchesAreRejected() throws {
        let result = try qualify(estimate: [rows([
            row(metric: requiredMetric, value: "20.0", unit: "watt"),
            row(metric: "inference.estimated_tokens_per_second", value: "5", unit: "tokens_per_second"),
            row(metric: perDeviceMetric, value: "20.0"),
        ])])
        XCTAssertEqual(result.rows.map(\.rejections), [[.unitMismatch], [.unsupportedMetric], []])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.noQualifiedRequiredEstimate])
    }

    // MARK: Mismatched build revision (rapid edit)

    func testEstimateForAnEarlierRevisionCannotProduceAVerdictAfterAnEdit() throws {
        let result = try qualify(build: [(["revision"], .number(2))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.differentBuildRevision])
        XCTAssertTrue(result.rows.allSatisfy { $0.rejections == [.mismatchedBuild] })
        XCTAssertEqual(result.buildRevision, "2")
        XCTAssertEqual(result.estimateBuildRevision, "1")
    }

    func testEstimateForAnotherBuildCannotProduceAVerdict() throws {
        let result = try qualify(estimate: [(["build_id"], .string("build.fixture.other"))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.differentBuild])
        XCTAssertTrue(result.rows.allSatisfy { $0.rejections.first == .mismatchedBuild })
    }

    func testResultIsCurrentOnlyForTheRevisionItWasComputedFor() throws {
        let result = try qualify()
        let same = try BuildTransfer.snapshot(fromDraftJSON: input("build", []))
        let edited = try BuildTransfer.snapshot(fromDraftJSON: input("build", [(["revision"], .number(2))]))
        let other = try BuildTransfer.snapshot(fromDraftJSON: input("build", [(["id"], .string("build.fixture.other"))]))
        XCTAssertTrue(result.describes(same))
        XCTAssertFalse(result.describes(edited))
        XCTAssertFalse(result.describes(other))
    }

    func testCatalogOtherThanTheLockedSnapshotLeavesThePoolUnknown() throws {
        let result = try qualify(catalog: [(["id"], .string("catalog.fixture.other"))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.catalogMismatch, .memoryPoolUnknown])
        XCTAssertNil(result.pool)
        XCTAssertNil(result.weightsOnlyReferenceGB)
    }

    // MARK: Insufficient memory-pool evidence

    func testZeroStatedDeviceMemoryLeavesTheVerdictUnknown() throws {
        // Frozen v1 allows 0, as a CPU or shared-memory device may report.
        // That states no dedicated pool, so nothing can be shown to fit in it.
        let result = try qualify(catalog: [try catalogItem("cat.accelerator.fixture", ["spec", "vram_gb"], .number(0))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.memoryPoolUnknown])
        XCTAssertNil(result.pool)
        XCTAssertEqual(result.bounds, [])
    }

    func testDeviceCountBeyondTheSupportedBoundLeavesThePoolUnknown() throws {
        let result = try qualify(build: [try selection("sel_accelerator", ["settings", "device_count"], .number(4097))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.memoryPoolUnknown])
    }

    func testAcceleratorVersionNotInTheCatalogLeavesThePoolUnknown() throws {
        let result = try qualify(build: [try selection("sel_accelerator", ["catalog_item_version"], .string("2099.01-other"))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.memoryPoolUnknown])
    }

    func testMultipleDevicesNeedAQualifiedPerDeviceEstimate() throws {
        let twoDevices = try selection("sel_accelerator", ["settings", "device_count"], .number(2))
        let aggregateOnly = try qualify(build: [twoDevices],
                                        estimate: [rows([row(metric: requiredMetric, value: "40.0")])])
        XCTAssertEqual(aggregateOnly.verdict, .unknown)
        XCTAssertEqual(aggregateOnly.unknownReasons, [.noQualifiedPerDeviceEstimate])
        XCTAssertEqual(aggregateOnly.pool?.totalGB, try ContractDecimal("48"))
        XCTAssertTrue(aggregateOnly.cautions.contains(.deviceMemoryNotPooled))

        let fits = try qualify(build: [twoDevices], estimate: [rows([
            row(metric: requiredMetric, value: "40.0"), row(metric: perDeviceMetric, value: "20.0"),
        ])])
        XCTAssertEqual(fits.verdict, .fits)

        // The total fits across two devices, but one device would be over its own memory.
        let overOneDevice = try qualify(build: [twoDevices], estimate: [rows([
            row(metric: requiredMetric, value: "40.0"), row(metric: perDeviceMetric, value: "25.5"),
        ])])
        XCTAssertEqual(overOneDevice.verdict, .doesNotFit)
        XCTAssertEqual(overOneDevice.bounds.map(\.withinLimit), [true, false])
    }

    // MARK: Conservative bounds

    func testQualifiedEstimateAboveTheLimitDoesNotFit() throws {
        let result = try qualify(estimate: [rows([row(metric: requiredMetric, value: "24.000000000001"),
                                                  row(metric: perDeviceMetric, value: "20")])])
        XCTAssertEqual(result.verdict, .doesNotFit)
        XCTAssertEqual(result.bounds.first?.withinLimit, false)
    }

    func testAQualifiedBoundOverItsLimitIsANoFitWithNoUnknownReasons() throws {
        // One device: a per-device peak over the device's memory is decisive,
        // even though no required-memory row was supplied.
        let single = try qualify(estimate: [rows([row(metric: perDeviceMetric, value: "25.5")])])
        XCTAssertEqual(single.verdict, .doesNotFit)
        XCTAssertEqual(single.unknownReasons, [])
        // Two devices: the required total is over both devices' memory, even
        // though no per-device row was supplied.
        let twoDevices = try selection("sel_accelerator", ["settings", "device_count"], .number(2))
        let total = try qualify(build: [twoDevices], estimate: [rows([row(metric: requiredMetric, value: "48.5")])])
        XCTAssertEqual(total.verdict, .doesNotFit)
        XCTAssertEqual(total.unknownReasons, [])
    }

    func testEstimateExactlyAtTheLimitFits() throws {
        let result = try qualify(estimate: [rows([row(metric: requiredMetric, value: "24.00")])])
        XCTAssertEqual(result.verdict, .fits)
    }

    func testRepeatedQualifiedRowsUseTheLargestValue() throws {
        let result = try qualify(estimate: [rows([
            row(metric: requiredMetric, value: "18"), row(metric: requiredMetric, value: "26"), row(metric: requiredMetric, value: "22"),
        ])])
        XCTAssertEqual(result.verdict, .doesNotFit)
        XCTAssertEqual(result.bounds.first?.upperEstimateGB, try ContractDecimal("26"))
        XCTAssertEqual(result.bounds.first?.qualifiedRowCount, 3)
    }

    func testRejectedRowsCannotTurnAFitIntoANoFit() throws {
        let result = try qualify(estimate: [rows([
            row(metric: requiredMetric, value: "20"),
            row(metric: requiredMetric, value: "99", ids: [.string("sel_model")]),
            row(metric: requiredMetric, value: "99", confidence: "unverified"),
        ])])
        XCTAssertEqual(result.verdict, .fits)
        XCTAssertEqual(result.bounds.first?.upperEstimateGB, try ContractDecimal("20"))
        XCTAssertEqual(result.bounds.first?.qualifiedRowCount, 1)
        XCTAssertTrue(result.cautions.contains(.rejectedRowsIgnored))
    }

    // MARK: Confidence policy

    func testLabelsOutsideTheSuppliedPolicyStayUnknown() throws {
        let result = try qualify(policy: policy(["verified", "calibrated"]))
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.noQualifiedRequiredEstimate])
        XCTAssertTrue(result.rows.allSatisfy { $0.rejections == [.confidenceNotApproved] })
    }

    func testEmptyPolicyQualifiesNothing() throws {
        let result = try qualify(policy: policy([]))
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.bounds, [])
    }

    func testPolicyRejectsLabelsOutsideTheFrozenEnum() {
        XCTAssertThrowsError(try CapacityConfidencePolicy(acceptedConfidences: ["estimated", "likely"])) {
            XCTAssertEqual($0 as? CapacityQualificationError, .unsupportedConfidenceLabel)
        }
    }

    // MARK: Context and concurrency conditions

    func testStatedContextIsReportedExactlyAsTheBuildGivesIt() throws {
        let result = try qualify(build: [
            try selection("sel_context_policy", ["settings", "requested_context_tokens"], .number(8192)),
            try selection("sel_context_policy", ["settings", "reserved_output_tokens"], .number(0)),
        ])
        XCTAssertEqual(result.conditions?.requestedContextTokens, "8192")
        XCTAssertEqual(result.conditions?.reservedOutputTokens, "0")
        XCTAssertNil(result.conditions?.kvCachePrecision)
        let kv = try qualify(build: [try selection("sel_context_policy", ["settings", "kv_cache_precision"], .string("int8"))])
        XCTAssertEqual(kv.conditions?.kvCachePrecision, "int8")
    }

    func testUnstatedConcurrencyLeavesTheVerdictUnknown() throws {
        let result = try qualify(build: [
            (["objectives", "max_concurrency"], nil),
            try selection("sel_workload", ["settings", "concurrency"], nil),
        ])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.concurrencyUnstated])
    }

    func testDifferentConcurrencySourcesAreDisclosed() throws {
        let result = try qualify(build: [try selection("sel_workload", ["settings", "concurrency"], .number(8))])
        XCTAssertEqual(result.conditions?.maxConcurrency, "2")
        XCTAssertEqual(result.conditions?.workloadConcurrency, "8")
        XCTAssertTrue(result.cautions.contains(.concurrencySourcesDiffer))
        XCTAssertEqual(result.verdict, .fits)
    }

    // MARK: Configurations with nothing to qualify

    func testApiServedModelHasNoCapacityVerdict() throws {
        let result = try qualify(build: [try selection("sel_model", ["settings", "serving_mode"], .string("api"))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.noSelfHostedModel])
        XCTAssertNil(result.tuple)
        // Rows cannot be bound without a tuple, so none is shown as qualified.
        XCTAssertTrue(result.rows.allSatisfy { $0.rejections == [.configurationUnresolved] })
        XCTAssertTrue(result.cautions.contains(.rejectedRowsIgnored))
    }

    func testDisabledAcceleratorIsAMissingSelection() throws {
        let result = try qualify(build: [try selection("sel_accelerator", ["enabled"], .bool(false))])
        XCTAssertEqual(result.verdict, .unknown)
        XCTAssertEqual(result.unknownReasons, [.missingConfigurationSelection, .memoryPoolUnknown])
        XCTAssertTrue(result.rows.allSatisfy { $0.rejections.contains(.configurationUnresolved) })
    }

    func testDuplicateSelectionIdentityIsRejected() throws {
        let original = try XCTUnwrap(fixture("build").object?["selections"]?.array)
        let duplicate = try XCTUnwrap(original.first { $0.object?["id"]?.string == "sel_accelerator" })
        XCTAssertThrowsError(try qualify(build: [(["selections", String(original.count)], duplicate)])) {
            XCTAssertEqual($0 as? CapacityQualificationError, .ambiguousSelectionIdentity)
        }
    }
}
