import Foundation
import PlannerCore

/// A field from the bundled frozen contract, not a caller-defined JSON path.
/// Its definition describes representation and admission, not compatibility or
/// catalog-specific capability. No unit conversion or default is supplied.
public struct BuildEditableField: Sendable {
    public enum Scope: Equatable, Sendable {
        case selection(CatalogKind)
        case objectives
    }
    public enum ValueType: String, Sendable {
        case string, integer, number, boolean, array
    }
    public let scope: Scope
    public let name: String
    public let valueType: ValueType
    public let required: Bool
    public let definition: JSONValue
    fileprivate let schema: JSONValue
    fileprivate let document: String

    /// Stable UTF-8 name order. An empty settings object has no editable fields.
    public static func settings(for kind: CatalogKind) throws -> [Self] {
        try fields(scope: .selection(kind))
    }
    public static func objectives() throws -> [Self] {
        try fields(scope: .objectives)
    }
    private static func fields(scope: Scope) throws -> [Self] {
        let validator = try FrozenValidator()
        let document: String
        let container: JSONValue?
        switch scope {
        case .selection(let kind):
            document = "selection.schema.json"
            container = validator.schemas[document]?.object?["$defs"]?.object?["settings_" + kind.rawValue]
        case .objectives:
            document = "build.schema.json"
            container = validator.schemas[document]?.object?["properties"]?.object?["objectives"]
        }
        guard let container = container?.object,
              container["additionalProperties"] == .bool(false),
              let properties = container["properties"]?.object else { throw TransferError.unavailableSchema }
        let required = container["required"]?.array ?? []
        return try properties.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { name in
            let schema = properties[name]!
            let definition = try resolve(schema, document: document, validator: validator)
            guard let type = definition.object?["type"]?.string,
                  let valueType = ValueType(rawValue: type) else { throw TransferError.unavailableSchema }
            return Self(scope: scope, name: name, valueType: valueType,
                        required: required.contains(.string(name)), definition: definition,
                        schema: schema, document: document)
        }
    }
    /// Only the fixed bundled references are used. The original schema remains
    /// the validator input; this resolution supplies display metadata only.
    private static func resolve(_ schema: JSONValue, document: String, validator: FrozenValidator) throws -> JSONValue {
        guard let ref = schema.object?["$ref"]?.string else { return schema }
        let parts = ref.split(separator: "#", omittingEmptySubsequences: false)
        let file = parts[0].isEmpty ? document : String(parts[0])
        guard parts.count == 2, var target = validator.schemas[file] else { throw TransferError.unavailableSchema }
        for key in parts[1].split(separator: "/") {
            guard let next = target.object?[String(key)] else { throw TransferError.unavailableSchema }
            target = next
        }
        guard target.object?["$ref"] == nil else { throw TransferError.unavailableSchema }
        return target
    }
}

/// The existing bounded JSON decoder admits the supplied value before an edit
/// can retain it. A missing property uses `remove`, distinct from JSON null.
public struct BuildEditValue: Equatable, Sendable {
    public let value: JSONValue
    public init(json: Data) throws {
        var parser = try JSONParser(json)
        value = try parser.parse()
    }
}

public enum BuildFieldChange: Sendable {
    case set(BuildEditableField, BuildEditValue)
    case remove(BuildEditableField)
    fileprivate var field: BuildEditableField {
        switch self { case .set(let field, _), .remove(let field): field }
    }
}

public enum BuildSettingsTarget: Equatable, Sendable {
    case selectionSettings(selectionID: String)
    case objectives

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.objectives, .objectives): return true
        case (.selectionSettings(let a), .selectionSettings(let b)):
            return a.utf8.elementsEqual(b.utf8)
        default: return false
        }
    }
}

/// Resolved before/after inputs belong to the caller. Settings, names and this
/// Apple client never infer a deployment or production decision here.
public struct BuildEditEnvironment: Equatable, Sendable {
    public let mode: DependencyInvalidation.Mode?
    public let production: Bool?
    public init(mode: DependencyInvalidation.Mode?, production: Bool?) {
        self.mode = mode; self.production = production
    }
}

public enum BuildSettingsEditError: Error, Equatable, Sendable {
    case emptyChanges, duplicateField, fieldScopeMismatch, requiredField
    case missingSelection, ambiguousSelectionIdentity, unchangedValues
    case graphMismatch, unsupportedRevision
    case staleConfirmation
    /// The supplied payload is not the durable write of a later revision of the
    /// same Build. Nothing is retired and current analysis stays current.
    case unacknowledgedSave
    /// The Build's lifecycle does not permit editing in place (deployed or archived).
    /// Fork it into a new draft through the ordinary import/fork path instead.
    case lifecycleNotEditable
}

public enum BuildSettingsImpact: Sendable {
    /// Direct participation only; inactive/unknown is not an evaluator verdict.
    case selection(DependencyParticipantPlan)
    /// Frozen v1 supplies no field-level objective dependency map. Do not infer
    /// that unrelated old-revision results can be retained as current.
    case objectivesRequireFullRecheck
}

/// An immutable, uncommitted proposal. All analysis bound to the prior Build
/// revision must be retired from current presentation after a successful save.
/// The direct graph preview is not permission to reuse old-revision results.
/// Present through `BuildSettingsEditSession` to release the proposed snapshot.
/// The native owner supplies actual local identity and fresh inputs; confirmation
/// is a local review ceremony, not storage or security authority. The returned
/// snapshot still requires an expected-revision durable write.
public struct BuildSettingsEdit: Sendable {
    public let original: BuildSnapshot
    let proposed: BuildSnapshot
    let generation = UUID()
    public let graph: DependencyGraph
    public let target: BuildSettingsTarget
    /// Edited setting/objective names in request order, followed by `"lifecycle"`
    /// when the proposal also demotes the Build's lifecycle to `draft`.
    public let changedFieldNames: [String]
    /// The Build's lifecycle before, and in the proposal. An edit always proposes
    /// `draft`: edited settings are not validated, ready or deployed. Both are shown
    /// so a review can display a lifecycle demotion.
    public let lifecycleBefore: String
    public let lifecycleAfter: String
    public var lifecycleChanges: Bool { lifecycleBefore != lifecycleAfter }
    public let beforeEnvironment: BuildEditEnvironment
    public let afterEnvironment: BuildEditEnvironment
    public let impact: BuildSettingsImpact

    public static func prepare(
        build: BuildSnapshot, graph: DependencyGraph, target: BuildSettingsTarget,
        changes: [BuildFieldChange], before: BuildEditEnvironment, after: BuildEditEnvironment,
        updatedAt: String
    ) throws -> Self {
        guard !changes.isEmpty else { throw BuildSettingsEditError.emptyChanges }
        // Only not-yet-released builds may be edited in place. A deployed or archived
        // Build is never resurrected as a draft revision; the caller must fork it.
        // Draft, validated and ready are demoted to draft below.
        let lifecycle = build.value.object!["lifecycle"]!.string!
        guard Self.editableLifecycles.contains(lifecycle) else {
            throw BuildSettingsEditError.lifecycleNotEditable
        }
        let locks = build.locks.object!
        guard locks["dependency_graph_id"] == .string(graph.id),
              locks["dependency_graph_revision"] == .number(graph.revision) else {
            throw BuildSettingsEditError.graphMismatch
        }
        var object = build.value.object!
        var selections = object["selections"]!.array!
        var seen = Set<Data>()
        for selection in selections {
            guard seen.insert(Data(selection.object!["id"]!.string!.utf8)).inserted else {
                throw BuildSettingsEditError.ambiguousSelectionIdentity
            }
        }
        let scope: BuildEditableField.Scope
        let selectedIndex: Int?
        var values: [String: JSONValue]
        switch target {
        case .selectionSettings(let id):
            guard let index = selections.firstIndex(where: { $0.object!["id"] == .string(id) }) else {
                throw BuildSettingsEditError.missingSelection
            }
            let selection = selections[index].object!
            scope = .selection(CatalogKind(rawValue: selection["kind"]!.string!)!)
            selectedIndex = index; values = selection["settings"]!.object!
        case .objectives:
            scope = .objectives; selectedIndex = nil; values = object["objectives"]!.object!
        }
        let validator = try FrozenValidator()
        var fields = Set<Data>()
        var changed: [String] = []
        for change in changes {
            let field = change.field
            guard field.scope == scope else { throw BuildSettingsEditError.fieldScopeMismatch }
            guard fields.insert(Data(field.name.utf8)).inserted else { throw BuildSettingsEditError.duplicateField }
            switch change {
            case .set(_, let input):
                try validator.check(input.value, schema: field.schema, document: field.document)
                if values[field.name] != input.value { values[field.name] = input.value; changed.append(field.name) }
            case .remove:
                guard !field.required else { throw BuildSettingsEditError.requiredField }
                if values.removeValue(forKey: field.name) != nil { changed.append(field.name) }
            }
        }
        guard !changed.isEmpty else { throw BuildSettingsEditError.unchangedValues }
        if lifecycle != "draft" { changed.append("lifecycle") }
        if let index = selectedIndex {
            var selection = selections[index].object!
            selection["settings"] = .object(values); selections[index] = .object(selection)
            object["selections"] = .array(selections)
        } else { object["objectives"] = .object(values) }
        var revision = object["revision"]!.number!, one = Decimal(1), next = Decimal()
        guard NSDecimalAdd(&next, &revision, &one, .plain) == .noError, next > revision else {
            throw BuildSettingsEditError.unsupportedRevision
        }
        object["revision"] = .number(next)
        object["updated_at"] = .string(updatedAt)
        object["lifecycle"] = .string("draft")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let proposed = try BuildTransfer.snapshot(fromDraftJSON: encoder.encode(JSONValue.object(object)))
        let impact: BuildSettingsImpact
        if case .selection(let kind) = scope {
            impact = .selection(graph.affectedParticipants(changedKinds: [kind],
                before: build.dependencyContext(mode: before.mode, production: before.production),
                after: proposed.dependencyContext(mode: after.mode, production: after.production)))
        } else { impact = .objectivesRequireFullRecheck }
        return Self(original: build, proposed: proposed, graph: graph, target: target,
                    changedFieldNames: changed, lifecycleBefore: lifecycle, lifecycleAfter: "draft",
                    beforeEnvironment: before, afterEnvironment: after, impact: impact)
    }

    private static let editableLifecycles: Set<String> = ["draft", "validated", "ready"]
}

/// Display metadata for one presentation. This contains no edited values, raw
/// settings, private Build fields or saveable snapshot. IDs and graph impact are
/// local display content, not an export projection. Only the presenting actor
/// can confirm this token; copying a review does not create another confirmation.
public struct BuildSettingsReview: Sendable {
    public let owner: AlternativeSelectionOwner
    public let target: BuildSettingsTarget
    public let changedFieldNames: [String]
    public let lifecycleBefore: String
    public let lifecycleAfter: String
    public var lifecycleChanges: Bool { lifecycleBefore != lifecycleAfter }
    public let beforeEnvironment: BuildEditEnvironment
    public let afterEnvironment: BuildEditEnvironment
    public let impact: BuildSettingsImpact
    fileprivate let token: UUID
}

/// A bounded, one-shot local review, following AlternativeReplacementSession.
/// Reuses its existing store/draft/revision/selection-session owner shape. For an
/// objective editor, selectionSessionID identifies that editor presentation;
/// reopening either editor requires a new ID from the actual native controller.
///
/// The caller must invalidate on navigation, edits, unavailable inputs and
/// lifecycle/ownership changes, including A-to-B-to-A navigation. Current inputs
/// must come from that controller; this actor cannot discover a store or prove
/// caller authority. No persistence, network or analysis-store mutation occurs.
public actor BuildSettingsEditSession {
    private var pending: (review: BuildSettingsReview, edit: BuildSettingsEdit)?

    public init() {}

    /// Every presentation supersedes older callbacks, even identical proposals.
    public func present(_ edit: BuildSettingsEdit, owner: AlternativeSelectionOwner) -> BuildSettingsReview {
        let review = BuildSettingsReview(owner: owner, target: edit.target,
            changedFieldNames: edit.changedFieldNames, lifecycleBefore: edit.lifecycleBefore,
            lifecycleAfter: edit.lifecycleAfter, beforeEnvironment: edit.beforeEnvironment,
            afterEnvironment: edit.afterEnvironment, impact: edit.impact, token: UUID())
        pending = (review, edit)
        return review
    }

    public func invalidate() { pending = nil }

    /// Releases an uncommitted snapshot exactly once. Complete Build and graph
    /// values (not just their claimed IDs/revisions), the explicit environment,
    /// target, proposal generation and actual local owner must still match.
    /// A stale callback cannot consume a newer review; failure for the current
    /// token consumes it and requires a new presentation. After this returns the
    /// caller still uses DraftStore's expected revision, never retry-overwrites a
    /// competing save, and retires old analysis only after save acknowledgment.
    public func confirm(
        _ review: BuildSettingsReview, currentOwner: AlternativeSelectionOwner,
        currentEdit: BuildSettingsEdit, currentBuild: BuildSnapshot,
        currentGraph: DependencyGraph, currentTarget: BuildSettingsTarget,
        currentBefore: BuildEditEnvironment, currentAfter: BuildEditEnvironment
    ) throws -> BuildSnapshot {
        guard let pending, pending.review.token == review.token else {
            throw BuildSettingsEditError.staleConfirmation
        }
        self.pending = nil
        let edit = pending.edit
        guard currentOwner == pending.review.owner,
              currentEdit.generation == edit.generation,
              currentBuild.value == edit.original.value,
              currentGraph.value == edit.graph.value,
              currentTarget == edit.target,
              currentBefore == edit.beforeEnvironment,
              currentAfter == edit.afterEnvironment else {
            throw BuildSettingsEditError.staleConfirmation
        }
        return edit.proposed
    }
}

/// Retires analysis bound to an earlier Build revision once a settings or
/// objective edit has actually been saved. Preparing, presenting or confirming an
/// edit never touches analysis; a rejected edit, an unsaved confirmation or a
/// save that lost its expected-revision race keeps the last valid revision's
/// analysis exactly as it was.
public enum BuildSettingsAnalysisRetirement {
    /// The exact Build, revision and pinned inputs that analysis was computed for.
    /// Every lock member is included so a lock change is never treated as the
    /// same input. Values keep their wire spelling; numbers use plain decimal text.
    public static func identity(of build: BuildSnapshot) -> AnalysisIdentity {
        var locks: [String: String] = [:]
        for (key, value) in build.locks.object ?? [:] {
            locks[key] = text(value)
        }
        let revision = build.value.object?["revision"].map(text) ?? ""
        return AnalysisIdentity(buildID: build.id, revision: revision, versionLocks: locks)
    }

    /// Call after the durable store acknowledged the write, passing the payload it
    /// returned for that write. `confirmed` is the snapshot released by
    /// `BuildSettingsEditSession.confirm`; `original` is the Build the edit was
    /// prepared from. The store moves to the saved revision's identity, which drops
    /// both the current result and any pending request for the earlier revision,
    /// and makes late responses for it unacceptable.
    ///
    /// Throws `unacknowledgedSave`, changing nothing, unless the payload decodes to
    /// exactly `confirmed` and `confirmed` is a later revision of the same Build.
    public static func retire<Value: Sendable>(
        _ store: AnalysisStore<Value>, original: BuildSnapshot,
        confirmed: BuildSnapshot, savedPayload: Data
    ) async throws {
        try check(original: original, confirmed: confirmed, savedPayload: savedPayload)
        await store.select(identity(of: confirmed))
    }

    static func check(original: BuildSnapshot, confirmed: BuildSnapshot, savedPayload: Data) throws {
        guard let saved = try? BuildTransfer.snapshot(fromDraftJSON: savedPayload),
              saved == confirmed,
              confirmed.id.utf8.elementsEqual(original.id.utf8),
              let before = original.value.object?["revision"]?.number,
              let after = confirmed.value.object?["revision"]?.number,
              after > before else {
            throw BuildSettingsEditError.unacknowledgedSave
        }
    }

    private static func text(_ value: JSONValue) -> String {
        switch value {
        case .string(let string): return string
        case .number(let number): return NSDecimalNumber(decimal: number).stringValue
        default:
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }
}
