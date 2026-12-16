import Foundation

/// Top-level destinations of the planner's information architecture (#53).
///
/// The four sections are the prototype's complete decision journey: start or
/// resume a stack in Build, look for parts in Catalog, weigh options in Compare
/// and keep or reopen stacks in Library. Review before sharing is a step inside
/// Build, because a share always belongs to one stack.
public enum PlannerSection: String, CaseIterable, Codable, Sendable, Identifiable {
    case builder, catalog, compare, library

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .builder: "Build"
        case .catalog: "Catalog"
        case .compare: "Compare"
        case .library: "Library"
        }
    }

    public var systemImage: String {
        switch self {
        case .builder: "square.stack.3d.up"
        case .catalog: "books.vertical"
        case .compare: "square.split.2x1"
        case .library: "folder"
        }
    }
}

/// Screens pushed inside a section. Each route belongs to exactly one section,
/// so a restored or programmatic path can never show a screen in the wrong place.
public enum PlannerRoute: String, Codable, Hashable, Sendable {
    /// Review what a share of the active stack would contain (Build).
    case shareReview
    /// The active stack's saved revisions and explicit restoration (Build).
    case revisionHistory
    /// Where a component's details attach in the journey (Catalog).
    case componentDetail
    /// Where a side-by-side result attaches in the journey (Compare).
    case comparisonDetail

    public var section: PlannerSection {
        switch self {
        case .shareReview, .revisionHistory: .builder
        case .componentDetail: .catalog
        case .comparisonDetail: .compare
        }
    }

    /// Routes that describe the active stack make no sense without one.
    public var needsActiveStack: Bool {
        switch self {
        case .shareReview, .revisionHistory: true
        case .componentDetail, .comparisonDetail: false
        }
    }
}

/// The stack the user is working on, kept while they move between sections.
public struct ActiveStackContext: Codable, Equatable, Sendable {
    public let draftID: UUID
    public private(set) var title: String
    /// Unsaved editor input exists in memory. This is never restored after the
    /// app is relaunched, because only saved revisions are durable.
    public private(set) var hasUnsavedChanges: Bool

    public init(draftID: UUID, title: String, hasUnsavedChanges: Bool) {
        self.draftID = draftID
        self.title = Self.displayTitle(title)
        self.hasUnsavedChanges = hasUnsavedChanges
    }

    static func displayTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled draft" : trimmed
    }

    mutating func update(title: String, hasUnsavedChanges: Bool) {
        self.title = Self.displayTitle(title)
        self.hasUnsavedChanges = hasUnsavedChanges
    }
}

/// Value-typed navigation state for the planner shell.
///
/// Moving between sections never changes the active stack or another section's
/// path, so a user who leaves the stack for Catalog or Compare finds the same
/// stack, the same unsaved input and the same place when they come back.
public struct PlannerNavigationState: Equatable, Sendable {
    public static let formatVersion = 1

    public private(set) var section: PlannerSection = .builder
    public private(set) var activeStack: ActiveStackContext?
    private var builderPath: [PlannerRoute] = []
    private var catalogPath: [PlannerRoute] = []
    private var comparePath: [PlannerRoute] = []

    public init() {}

    // MARK: Sections and paths

    public mutating func select(_ section: PlannerSection) { self.section = section }

    public func path(for section: PlannerSection) -> [PlannerRoute] {
        switch section {
        case .builder: builderPath
        case .catalog: catalogPath
        case .compare: comparePath
        case .library: []
        }
    }

    /// Accepts only routes owned by `section`; foreign routes are dropped.
    /// Review before sharing and revision history need an active stack.
    public mutating func setPath(_ routes: [PlannerRoute], for section: PlannerSection) {
        let owned = routes.filter { $0.section == section && (!$0.needsActiveStack || activeStack != nil) }
        switch section {
        case .builder: builderPath = owned
        case .catalog: catalogPath = owned
        case .compare: comparePath = owned
        case .library: break
        }
    }

    /// Shows `route` in the section that owns it. Returns false when refused.
    @discardableResult
    public mutating func push(_ route: PlannerRoute) -> Bool {
        if route.needsActiveStack && activeStack == nil { return false }
        let owner = route.section
        setPath(path(for: owner) + [route], for: owner)
        section = owner
        return true
    }

    // MARK: Active stack

    /// A one-tap return is offered wherever the user is not already looking at
    /// the active stack itself.
    public var canReturnToStack: Bool {
        activeStack != nil && (section != .builder || !builderPath.isEmpty)
    }

    /// Returns to the active stack's own screen. Catalog and Compare keep their
    /// places so the user can go straight back to what they were looking at.
    @discardableResult
    public mutating func returnToStack() -> Bool {
        guard activeStack != nil else { return false }
        section = .builder
        builderPath = []
        return true
    }

    /// Mirrors the editor's selected draft into navigation.
    ///
    /// - The same draft only updates its title and unsaved state; the user's
    ///   section is left alone (this is also how a restored stack is confirmed).
    /// - A different draft becomes the active stack and opens in Build, and a
    ///   share review or revision history that belonged to the previous stack
    ///   is discarded.
    /// - No selection clears the stack and any of its screens.
    public mutating func sync(selectedDraft id: UUID?, title: String, hasUnsavedChanges: Bool) {
        guard let id else {
            if activeStack != nil { activeStack = nil; builderPath = [] }
            return
        }
        if activeStack?.draftID == id {
            activeStack?.update(title: title, hasUnsavedChanges: hasUnsavedChanges)
        } else {
            activeStack = ActiveStackContext(draftID: id, title: title, hasUnsavedChanges: hasUnsavedChanges)
            builderPath = []
            section = .builder
        }
    }

    // MARK: Scene restoration

    private struct Stored: Codable {
        var formatVersion: Int
        var section: PlannerSection
        var draftID: UUID?
        var builderPath: [PlannerRoute]
        var catalogPath: [PlannerRoute]
        var comparePath: [PlannerRoute]
    }

    /// A compact, versioned form for scene storage. Unsaved input, including
    /// the live stack name, is not part of it: after a relaunch the stack
    /// reopens at its last saved revision and takes its name from that record.
    public func encoded() -> String {
        let stored = Stored(formatVersion: Self.formatVersion, section: section,
                            draftID: activeStack?.draftID,
                            builderPath: builderPath, catalogPath: catalogPath, comparePath: comparePath)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(stored) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Restores a stored state. Empty, unreadable or newer-format input yields
    /// the default state rather than a partially trusted one.
    public init(restoring text: String) {
        self.init()
        guard let data = text.data(using: .utf8), !data.isEmpty,
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.formatVersion == Self.formatVersion else { return }
        section = stored.section
        if let id = stored.draftID {
            // The name is filled in from the saved record once it is reopened.
            activeStack = ActiveStackContext(draftID: id, title: "", hasUnsavedChanges: false)
        }
        setPath(stored.builderPath, for: .builder)
        setPath(stored.catalogPath, for: .catalog)
        setPath(stored.comparePath, for: .compare)
    }
}
