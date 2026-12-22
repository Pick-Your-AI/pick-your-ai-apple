import SwiftUI
import PlannerData

/// Interaction prototype for the planner's information architecture (#53).
///
/// Compact widths use a tab bar; regular widths (iPad, large windows) use a
/// sidebar. Both share one `PlannerNavigationState` and one editor model, so a
/// size change or a trip to Catalog or Compare keeps the active stack, its
/// unsaved input and each section's place. Catalog and Compare are labelled
/// placeholders: they show where later screens attach and present no data.
public struct PlannerRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @StateObject private var library: DraftLibraryModel
    @SceneStorage("plannerNavigation") private var storedNavigation = ""
    @State private var navigation = PlannerNavigationState()
    @State private var restored = false

    public init(store: DraftStore) {
        _library = StateObject(wrappedValue: DraftLibraryModel(store: store))
    }

    private var usesSidebar: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular
        #else
        true
        #endif
    }

    public var body: some View {
        Group {
            if usesSidebar { sidebarLayout } else { tabLayout }
        }
        .task {
            guard !restored else { return }
            restored = true
            navigation = PlannerNavigationState(restoring: storedNavigation)
            await library.refresh()
            if let id = navigation.activeStack?.draftID { await library.open(id: id) }
            syncStack()
        }
        .onChange(of: navigation) { _, state in storedNavigation = state.encoded() }
        .onChange(of: library.selected?.id) { _, _ in if restored { syncStack() } }
        .onChange(of: library.title) { _, _ in if restored { syncStack() } }
        .onChange(of: library.dirty) { _, _ in if restored { syncStack() } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await library.save() } }
        }
    }

    private func syncStack() {
        navigation.sync(selectedDraft: library.selected?.id, title: library.title,
                        hasUnsavedChanges: library.dirty)
    }

    private var sectionBinding: Binding<PlannerSection> {
        Binding(get: { navigation.section }, set: { navigation.select($0) })
    }

    private func pathBinding(_ section: PlannerSection) -> Binding<[PlannerRoute]> {
        Binding(get: { navigation.path(for: section) }, set: { navigation.setPath($0, for: section) })
    }

    // MARK: Layouts

    private var tabLayout: some View {
        TabView(selection: sectionBinding) {
            ForEach(PlannerSection.allCases) { section in
                sectionView(section)
                    .tabItem { Label(section.title, systemImage: section.systemImage) }
                    .tag(section)
            }
        }
    }

    private var sidebarLayout: some View {
        NavigationSplitView {
            List(selection: Binding<PlannerSection?>(
                get: { navigation.section }, set: { if let section = $0 { navigation.select(section) } })) {
                ForEach(PlannerSection.allCases) { section in
                    NavigationLink(value: section) { Label(section.title, systemImage: section.systemImage) }
                        .accessibilityIdentifier("section-\(section.rawValue)")
                }
            }
            .navigationTitle("Pick Your AI")
        } detail: {
            sectionView(navigation.section)
        }
    }

    @ViewBuilder
    private func sectionView(_ section: PlannerSection) -> some View {
        switch section {
        case .builder:
            NavigationStack(path: pathBinding(.builder)) {
                BuilderHome(library: library, navigation: $navigation)
                    .navigationDestination(for: PlannerRoute.self) { route in destination(route) }
            }
        case .catalog:
            NavigationStack(path: pathBinding(.catalog)) {
                PrototypeSection(
                    title: "Catalog",
                    explanation: "Catalog search, filters and component details are not connected in this build. This screen marks where they join the journey.",
                    linkTitle: "Component details", route: .componentDetail)
                .navigationDestination(for: PlannerRoute.self) { route in destination(route) }
                .safeAreaInset(edge: .top) { StackContextBar(navigation: $navigation) }
            }
        case .compare:
            NavigationStack(path: pathBinding(.compare)) {
                PrototypeSection(
                    title: "Compare",
                    explanation: "Side-by-side comparison is not connected in this build. This screen marks where it joins the journey.",
                    linkTitle: "Comparison result", route: .comparisonDetail)
                .navigationDestination(for: PlannerRoute.self) { route in destination(route) }
                .safeAreaInset(edge: .top) { StackContextBar(navigation: $navigation) }
            }
        case .library:
            DraftLibraryView(model: library, header: AnyView(StackContextBar(navigation: $navigation)))
        }
    }

    @ViewBuilder
    private func destination(_ route: PlannerRoute) -> some View {
        switch route {
        case .shareReview: ShareReview(library: library)
        case .revisionHistory: RevisionHistoryScreen(library: library)
        case .componentDetail:
            PlaceholderDetail(title: "Component details",
                              text: "No component data is shown in this prototype. Compatibility is unknown. Pricing is unknown.")
                .safeAreaInset(edge: .top) { StackContextBar(navigation: $navigation) }
        case .comparisonDetail:
            PlaceholderDetail(title: "Comparison result",
                              text: "No comparison is calculated in this prototype. Nothing here is a recommendation.")
                .safeAreaInset(edge: .top) { StackContextBar(navigation: $navigation) }
        }
    }
}

/// Shown outside Build whenever a stack is active: names the stack, says in
/// words whether it has unsaved changes, and returns to it with one tap.
struct StackContextBar: View {
    @Binding var navigation: PlannerNavigationState

    var body: some View {
        if let stack = navigation.activeStack, navigation.canReturnToStack {
            HStack {
                VStack(alignment: .leading) {
                    Text("Working on \(stack.title)").font(.subheadline)
                    Text(stack.hasUnsavedChanges ? "Unsaved changes" : "All changes saved locally")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("stackSaveState")
                }
                .accessibilityElement(children: .combine)
                Spacer()
                Button("Return to stack") { navigation.returnToStack() }
                    .accessibilityHint("Opens \(stack.title) in Build")
                    .accessibilityIdentifier("returnToStack")
            }
            .padding(.horizontal).padding(.vertical, 8)
            .background(.bar)
        }
    }
}

/// The Build section: discovery when no stack is active, otherwise the active
/// stack's editor, which stays on screen (not in a sheet) so the user can move
/// to another section and come back to unsaved input.
struct BuilderHome: View {
    @ObservedObject var library: DraftLibraryModel
    @Binding var navigation: PlannerNavigationState
    @State private var confirmDiscard = false

    var body: some View {
        Form {
            if library.selected != nil { activeStack } else { discovery }
            if let notice = library.notice {
                Text(notice).foregroundStyle(.red).accessibilityIdentifier("operationNotice")
            }
        }
        .navigationTitle(library.selected == nil ? "Build" : navigation.activeStack?.title ?? "Build")
        .disabled(library.busy)
        .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard) {
            Button("Discard changes", role: .destructive) { library.close() }
        }
    }

    @ViewBuilder private var discovery: some View {
        Section {
            Text("Plan an AI stack on this device. Start a stack, look for parts, compare options and review before sharing.")
            Text("Local drafts only. Compatibility is unknown. Pricing is unknown. No evaluation or service connection is available.")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("evidenceNotice")
        }
        Section {
            Button("Start a new stack", systemImage: "plus") { Task { await library.create() } }
                .accessibilityIdentifier("newStack")
            Button("Open a saved stack", systemImage: "folder") { navigation.select(.library) }
                .accessibilityIdentifier("openLibrary")
        }
    }

    @ViewBuilder private var activeStack: some View {
        Section("Stack name") {
            TextField("Stack name", text: $library.title).accessibilityIdentifier("draftTitle")
        }
        Section("Parts list and notes") {
            TextEditor(text: $library.notes).frame(minHeight: 140)
                .accessibilityLabel("Parts list and notes").accessibilityIdentifier("draftNotes")
            Text(library.dirty ? "Unsaved changes" : library.status).accessibilityIdentifier("saveStatus")
            Button("Save") { Task { await library.save() } }
                .disabled(!library.dirty).accessibilityIdentifier("saveDraft")
        }
        Section("Next steps") {
            Button("Find parts in Catalog", systemImage: PlannerSection.catalog.systemImage) { navigation.select(.catalog) }
                .accessibilityIdentifier("goCatalog")
            Button("Compare options", systemImage: PlannerSection.compare.systemImage) { navigation.select(.compare) }
                .accessibilityIdentifier("goCompare")
            Button("Review before sharing", systemImage: "square.and.arrow.up") { navigation.push(.shareReview) }
                .accessibilityIdentifier("reviewShare")
            Button("Revision history", systemImage: "clock.arrow.circlepath") { navigation.push(.revisionHistory) }
                .accessibilityIdentifier("revisionHistory")
        }
        Section {
            Text("Compatibility: unknown. Pricing: unknown. Saving notes does not create a validated build.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Close stack") {
                if library.dirty { confirmDiscard = true } else { library.close() }
            }
            .accessibilityIdentifier("closeStack")
        }
    }
}

/// Review before sharing: says what a share would hold. Nothing is published.
struct ShareReview: View {
    @ObservedObject var library: DraftLibraryModel

    var body: some View {
        Form {
            Section("A share would include") {
                Text(library.title.isEmpty ? "Untitled draft" : library.title)
                Text("The last saved revision of the parts list and notes")
            }
            Section("Not included") {
                Text("Unsaved changes and earlier saved revisions")
            }
            Section {
                Text(library.dirty ? "This stack has unsaved changes. Save first so the share matches what you see."
                                   : "Sharing is not available in this build. Nothing has been published.")
                    .accessibilityIdentifier("shareState")
            }
        }
        .navigationTitle("Review before sharing")
    }
}

/// The active stack's saved revisions, pushed inside Build so restoring an
/// earlier revision stays one step from the stack and keeps the editor's guards.
struct RevisionHistoryScreen: View {
    @ObservedObject var library: DraftLibraryModel
    @State private var pendingRestore: DraftRecord?

    var body: some View {
        Form {
            if library.dirty {
                Text("This stack has unsaved changes. Save or discard them in Build before restoring a revision.")
                    .accessibilityIdentifier("historyUnsavedNotice")
            }
            RevisionHistorySection(model: library, pendingRestore: $pendingRestore)
            Section {
                Text(library.dirty ? "Unsaved changes" : library.status).accessibilityIdentifier("saveStatus")
                if let notice = library.notice {
                    Text(notice).foregroundStyle(.red).accessibilityIdentifier("operationNotice")
                }
            }
        }
        .disabled(library.busy)
        .navigationTitle("Revision history")
        .restoreConfirmation(model: library, pendingRestore: $pendingRestore)
    }
}

struct PrototypeSection: View {
    let title: String
    let explanation: String
    let linkTitle: String
    let route: PlannerRoute

    var body: some View {
        List {
            Section { Text(explanation) }
            Section {
                NavigationLink(value: route) { Text(linkTitle) }
                    .accessibilityIdentifier("prototype-\(route.rawValue)")
            }
        }
        .navigationTitle(title)
    }
}

struct PlaceholderDetail: View {
    let title: String
    let text: String

    var body: some View {
        List { Text(text) }.navigationTitle(title)
    }
}
