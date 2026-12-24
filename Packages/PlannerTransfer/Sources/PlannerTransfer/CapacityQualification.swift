import Foundation
import PlannerCore

/// Errors carry no supplied identifiers, assumptions or source text.
public enum CapacityQualificationError: Error, Equatable, Sendable {
    case unsupportedConfidenceLabel, ambiguousSelectionIdentity
}

/// The receiving confidence policy is supplied by its owner. There is no default:
/// an empty policy qualifies nothing, so every verdict stays unknown. Labels are
/// the frozen-v1 enum; accepting a label does not verify that it is true.
public struct CapacityConfidencePolicy: Equatable, Sendable {
    public static let frozenLabels: Set<String> = ["verified", "calibrated", "estimated", "unverified"]
    public let acceptedConfidences: Set<String>

    public init(acceptedConfidences: Set<String>) throws {
        guard acceptedConfidences.isSubset(of: Self.frozenLabels) else {
            throw CapacityQualificationError.unsupportedConfidenceLabel
        }
        self.acceptedConfidences = acceptedConfidences
    }
}

/// The one enabled selection of each kind that a capacity estimate must name.
public struct CapacityConfigurationTuple: Equatable, Sendable {
    public let modelSelectionID: String
    public let contextPolicySelectionID: String
    public let inferenceEngineSelectionID: String
    public let acceleratorSelectionID: String
}

/// Device memory as the catalog states it. The total is per-device memory times
/// the selected device count; it is not pooled, unified or allocatable memory.
public struct CapacityMemoryPool: Equatable, Sendable {
    public let acceleratorItemID: String
    public let acceleratorItemVersion: String
    public let perDeviceGB: ContractDecimal
    public let deviceCount: Int
    public let totalGB: ContractDecimal
}

/// Exact stated conditions a verdict holds under. Nil means the build does not
/// state the value; nothing is defaulted or derived from the catalog maximum.
public struct CapacityConditions: Equatable, Sendable {
    public let requestedContextTokens: String?
    public let reservedOutputTokens: String?
    public let kvCachePrecision: String?
    public let maxConcurrency: String?
    public let workloadConcurrency: String?
    public let maxBatchTokens: String?
    public let modelPrecision: String?
    public let tensorParallelSize: String?
}

public enum CapacityRowRejection: String, CaseIterable, Sendable {
    /// The estimate names another build or revision than the one being planned.
    case mismatchedBuild
    /// The build has no single selected tuple, so no row can be bound to one.
    case configurationUnresolved
    case unsupportedMetric, unitMismatch, unreadableValue, unknownSelection
    /// No context-policy binding: at most a weights figure, never KV cache or concurrency.
    case weightsOnly
    case wrongContextPolicy, modelNotBound, wrongModel
    case runtimeNotBound, wrongRuntime, acceleratorNotBound, wrongAccelerator
    case confidenceNotApproved
}

/// One reported row in source order with every reason it cannot support a verdict.
public struct CapacityEvidenceRow: Equatable, Sendable {
    public let position: Int
    public let metric: String
    public let value: String
    public let unit: String
    public let estimatorID: String
    public let estimatorVersion: String
    public let confidence: String
    public let assumptions: [String]
    public let rejections: [CapacityRowRejection]
    public var isQualified: Bool { rejections.isEmpty }
}

public enum CapacityBoundKind: String, Sendable {
    /// `inference.estimated_required_vram_gb` against the device total.
    case required
    /// `inference.estimated_peak_per_device_vram_gb` against one device.
    case perDevicePeak
}

/// The largest qualified estimate for a metric against its limit. Repeated rows
/// are never averaged or paired; the highest one is the conservative bound.
public struct CapacityBound: Equatable, Sendable {
    public let kind: CapacityBoundKind
    public let upperEstimateGB: ContractDecimal
    public let limitGB: ContractDecimal
    public let qualifiedRowCount: Int
    public var withinLimit: Bool { upperEstimateGB <= limitGB }
}

public enum CapacityFitVerdict: String, Sendable {
    case fits, doesNotFit, unknown
}

public enum CapacityUnknownReason: String, Sendable {
    case differentBuild, differentBuildRevision, catalogMismatch
    case noSelfHostedModel, ambiguousConfiguration, missingConfigurationSelection
    case memoryPoolUnknown, contextUnstated, concurrencyUnstated
    case noQualifiedRequiredEstimate, noQualifiedPerDeviceEstimate
}

public enum CapacityCaution: String, Sendable {
    /// Rows are reported estimates, not measurements on this hardware.
    case estimatesNotMeasurements
    /// An accepted confidence label is policy admission, not verification.
    case confidenceLabelsNotVerified
    /// The catalog's weights-only figure is shown for reference and never used.
    case weightsOnlyReferenceNotUsed
    /// Several devices are separate memory; each must fit on its own.
    case deviceMemoryNotPooled
    /// The build objective and workload selection give different concurrency.
    case concurrencySourcesDiffer
    /// Some supplied rows could not be used.
    case rejectedRowsIgnored
}

/// Read-only qualification of one external estimate for the visible build revision.
/// A fit verdict needs a qualified aggregate estimate bound to the complete selected
/// model, context policy, runtime and accelerator, stated context and concurrency,
/// and a known memory pool. Weights-only, mismatched, wrongly bound or unapproved
/// rows never produce a verdict in either direction. Nothing here estimates,
/// measures, persists or verifies evidence.
public struct CapacityQualification: Equatable, Sendable {
    public static let requiredMetric = "inference.estimated_required_vram_gb"
    public static let perDeviceMetric = "inference.estimated_peak_per_device_vram_gb"
    private static let maximumDeviceCount = 4096

    public let buildID: String
    public let buildRevision: String
    public let estimateID: String
    public let estimateBuildRevision: String
    public let generatedAt: String
    public let tuple: CapacityConfigurationTuple?
    public let pool: CapacityMemoryPool?
    public let conditions: CapacityConditions?
    /// The model catalog's `min_weights_vram_gb`, exact text. Display only.
    public let weightsOnlyReferenceGB: String?
    public let rows: [CapacityEvidenceRow]
    public let bounds: [CapacityBound]
    public let verdict: CapacityFitVerdict
    public let unknownReasons: [CapacityUnknownReason]
    public let cautions: [CapacityCaution]

    /// True only for the build identity and revision this result was computed for.
    /// A later edit makes the result historical; it is never relabeled as current.
    public func describes(_ build: BuildSnapshot) -> Bool {
        build.id.utf8.elementsEqual(buildID.utf8)
            && Self.text(build.value.object?["revision"]) == buildRevision
    }

    public static func qualify(build: BuildSnapshot, estimate: ResourceEstimate,
                               catalog: CatalogSnapshot,
                               policy: CapacityConfidencePolicy) throws -> Self {
        let buildObject = build.value.object!
        var selectionsByID: [String: [String: JSONValue]] = [:]
        for value in buildObject["selections"]!.array! {
            let selection = value.object!
            guard selectionsByID.updateValue(selection, forKey: selection["id"]!.string!) == nil else {
                throw CapacityQualificationError.ambiguousSelectionIdentity
            }
        }
        let selections = buildObject["selections"]!.array!.map { $0.object! }
        var reasons: [CapacityUnknownReason] = []
        var cautions: [CapacityCaution] = [.estimatesNotMeasurements, .confidenceLabelsNotVerified]

        let buildRevision = text(buildObject["revision"]) ?? ""
        let estimateRevision = text(estimate.value.object?["build_revision"]) ?? ""
        let sameBuild = build.id.utf8.elementsEqual(estimate.buildID.utf8)
        let sameRevision = buildRevision == estimateRevision
        if !sameBuild { reasons.append(.differentBuild) }
        else if !sameRevision { reasons.append(.differentBuildRevision) }
        let catalogMatches = build.locks.object?["catalog_snapshot_id"] == .string(catalog.id)
        if !catalogMatches { reasons.append(.catalogMismatch) }

        // Resolve the complete selected configuration tuple.
        let enabled = selections.filter { $0["enabled"] == .bool(true) }
        func only(_ kind: String, where accept: ([String: JSONValue]) -> Bool = { _ in true })
            -> (selection: [String: JSONValue]?, count: Int) {
            let matches = enabled.filter { $0["kind"] == .string(kind) && accept($0) }
            return (matches.count == 1 ? matches[0] : nil, matches.count)
        }
        let model = only("model") { $0["settings"]?.object?["serving_mode"] == .string("weights") }
        let context = only("context_policy")
        let engine = only("inference_engine")
        let accelerator = only("accelerator")
        if model.count == 0 { reasons.append(.noSelfHostedModel) }
        let others = [context.count, engine.count, accelerator.count]
        if model.count > 1 || others.contains(where: { $0 > 1 }) { reasons.append(.ambiguousConfiguration) }
        if others.contains(0) { reasons.append(.missingConfigurationSelection) }
        var tuple: CapacityConfigurationTuple?
        if let m = model.selection, let c = context.selection, let e = engine.selection, let a = accelerator.selection {
            tuple = CapacityConfigurationTuple(
                modelSelectionID: m["id"]!.string!, contextPolicySelectionID: c["id"]!.string!,
                inferenceEngineSelectionID: e["id"]!.string!, acceleratorSelectionID: a["id"]!.string!)
        }

        // Memory pool from the locked catalog item the accelerator selection pins.
        var pool: CapacityMemoryPool?
        if catalogMatches, let selected = accelerator.selection,
           let item = uniqueItem(catalog, selected, kind: .accelerator),
           let perDevice = decimal(item.spec["vram_gb"]),
           let count = deviceCount(selected["settings"]?.object?["device_count"]) {
            var total = perDevice
            for _ in 1..<count { total = total + perDevice }
            pool = CapacityMemoryPool(acceleratorItemID: item.id, acceleratorItemVersion: item.version,
                                      perDeviceGB: perDevice, deviceCount: count, totalGB: total)
        }
        if pool == nil { reasons.append(.memoryPoolUnknown) }
        if let pool, pool.deviceCount > 1 { cautions.append(.deviceMemoryNotPooled) }

        var weightsReference: String?
        if catalogMatches, let selected = model.selection,
           let item = uniqueItem(catalog, selected, kind: .model) {
            weightsReference = text(item.spec["min_weights_vram_gb"])
            if weightsReference != nil { cautions.append(.weightsOnlyReferenceNotUsed) }
        }

        // Context and concurrency are stated by the build, never assumed.
        var conditions: CapacityConditions?
        if tuple != nil {
            let contextSettings = context.selection?["settings"]?.object
            let workload = only("workload").selection?["settings"]?.object
            let built = CapacityConditions(
                requestedContextTokens: text(contextSettings?["requested_context_tokens"]),
                reservedOutputTokens: text(contextSettings?["reserved_output_tokens"]),
                kvCachePrecision: text(contextSettings?["kv_cache_precision"]),
                maxConcurrency: text(buildObject["objectives"]?.object?["max_concurrency"]),
                workloadConcurrency: text(workload?["concurrency"]),
                maxBatchTokens: text(engine.selection?["settings"]?.object?["max_batch_tokens"]),
                modelPrecision: text(model.selection?["settings"]?.object?["precision"]),
                tensorParallelSize: text(engine.selection?["settings"]?.object?["tensor_parallel_size"]))
            if built.requestedContextTokens == nil { reasons.append(.contextUnstated) }
            if built.maxConcurrency == nil && built.workloadConcurrency == nil { reasons.append(.concurrencyUnstated) }
            if let left = built.maxConcurrency, let right = built.workloadConcurrency, left != right {
                cautions.append(.concurrencySourcesDiffer)
            }
            conditions = built
        }

        // Qualify every row in source order. Rejections are cumulative.
        let rows: [CapacityEvidenceRow] = estimate.estimates.enumerated().map { position, value in
            let record = value.object!
            let metric = record["metric"]!.string!
            let unit = record["unit"]!.string!
            let reported = record["value"]!.string!
            let confidence = record["confidence"]!.string!
            var rejections: [CapacityRowRejection] = []
            if !sameBuild || !sameRevision { rejections.append(.mismatchedBuild) }
            if metric != requiredMetric && metric != perDeviceMetric { rejections.append(.unsupportedMetric) }
            else if unit != "gb" { rejections.append(.unitMismatch) }
            if (try? ContractDecimal(reported)) == nil { rejections.append(.unreadableValue) }
            let ids = record["selection_ids"]!.array!.map { $0.string! }
            let named = ids.compactMap { selectionsByID[$0] }
            if named.count != ids.count { rejections.append(.unknownSelection) }
            if tuple == nil { rejections.append(.configurationUnresolved) }
            if let tuple {
                func checkBinding(_ kind: String, _ expected: String,
                           missing: CapacityRowRejection, wrong: CapacityRowRejection) {
                    let ofKind = named.filter { $0["kind"] == .string(kind) }.map { $0["id"]!.string! }
                    if ofKind.isEmpty { rejections.append(missing) }
                    else if ofKind.contains(where: { !$0.utf8.elementsEqual(expected.utf8) }) { rejections.append(wrong) }
                }
                checkBinding("model", tuple.modelSelectionID, missing: .modelNotBound, wrong: .wrongModel)
                checkBinding("context_policy", tuple.contextPolicySelectionID, missing: .weightsOnly, wrong: .wrongContextPolicy)
                checkBinding("inference_engine", tuple.inferenceEngineSelectionID, missing: .runtimeNotBound, wrong: .wrongRuntime)
                checkBinding("accelerator", tuple.acceleratorSelectionID, missing: .acceleratorNotBound, wrong: .wrongAccelerator)
            }
            if !policy.acceptedConfidences.contains(confidence) { rejections.append(.confidenceNotApproved) }
            return CapacityEvidenceRow(
                position: position, metric: metric, value: reported, unit: unit,
                estimatorID: record["estimator_id"]!.string!,
                estimatorVersion: record["estimator_version"]!.string!, confidence: confidence,
                assumptions: record["assumptions"]!.array!.map { $0.string! }, rejections: rejections)
        }
        if rows.contains(where: { !$0.isQualified }) { cautions.append(.rejectedRowsIgnored) }

        // Conservative bounds use only qualified rows and only a known pool.
        var bounds: [CapacityBound] = []
        func addBound(_ kind: CapacityBoundKind, metric: String, limit: ContractDecimal) {
            let values = rows.filter { $0.isQualified && $0.metric == metric }.map { try! ContractDecimal($0.value) }
            guard let upper = values.max() else { return }
            bounds.append(CapacityBound(kind: kind, upperEstimateGB: upper, limitGB: limit,
                                        qualifiedRowCount: values.count))
        }
        if let pool, tuple != nil {
            addBound(.required, metric: requiredMetric, limit: pool.totalGB)
            addBound(.perDevicePeak, metric: perDeviceMetric, limit: pool.perDeviceGB)
        }
        // A qualified bound over its limit is decisive for no fit; a missing
        // estimate only stops a fit. A known verdict never has unknown reasons.
        let verdict: CapacityFitVerdict
        if !reasons.isEmpty { verdict = .unknown }
        else if bounds.contains(where: { !$0.withinLimit }) { verdict = .doesNotFit }
        else {
            if !bounds.contains(where: { $0.kind == .required }) { reasons.append(.noQualifiedRequiredEstimate) }
            if let pool, pool.deviceCount > 1, !bounds.contains(where: { $0.kind == .perDevicePeak }) {
                reasons.append(.noQualifiedPerDeviceEstimate)
            }
            verdict = reasons.isEmpty ? .fits : .unknown
        }

        return Self(buildID: build.id, buildRevision: buildRevision, estimateID: estimate.id,
                    estimateBuildRevision: estimateRevision, generatedAt: estimate.generatedAt,
                    tuple: tuple, pool: pool, conditions: conditions,
                    weightsOnlyReferenceGB: weightsReference, rows: rows, bounds: bounds,
                    verdict: verdict, unknownReasons: reasons, cautions: cautions)
    }

    private static func uniqueItem(_ catalog: CatalogSnapshot, _ selection: [String: JSONValue],
                                   kind: CatalogKind) -> CatalogItem? {
        let matches = catalog.items.filter {
            selection["catalog_item_id"] == .string($0.id)
                && selection["catalog_item_version"] == .string($0.version) && $0.kind == kind
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Exact display text for a stated scalar. Absence stays nil.
    private static func text(_ value: JSONValue?) -> String? {
        switch value {
        case .string(let text)?: return text
        case .number(let number)?: return number.description
        case .bool(let flag)?: return flag ? "true" : "false"
        default: return nil
        }
    }

    private static func decimal(_ value: JSONValue?) -> ContractDecimal? {
        guard case .number(let number)? = value, number > 0 else { return nil }
        return try? ContractDecimal(number.description)
    }

    private static func deviceCount(_ value: JSONValue?) -> Int? {
        guard case .number(let number)? = value,
              let count = Int(number.description), (1...maximumDeviceCount).contains(count) else { return nil }
        return count
    }
}
