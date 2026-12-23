import SwiftUI
import PlannerCatalog

/// A visibly synthetic read-only browsing surface. Choosing a row inspects its
/// exact pinned identity; this view receives no draft store or selection writer.
public struct CatalogBrowserView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model: CatalogBrowserModel
    @State private var searchText: String
    @State private var inspected: CatalogBrowserRow?
    @State private var choosingKinds = false
    @FocusState private var searchFocused: Bool
    private let embedsInNavigationStack: Bool

    public init() {
        let initial = CatalogBrowserModel.preview()
        _model = StateObject(wrappedValue: initial)
        _searchText = State(initialValue: initial.filters.query)
        embedsInNavigationStack = true
    }

    init(model: CatalogBrowserModel, embedsInNavigationStack: Bool = false) {
        _model = StateObject(wrappedValue: model)
        _searchText = State(initialValue: model.filters.query)
        self.embedsInNavigationStack = embedsInNavigationStack
    }

    public var body: some View {
        if embedsInNavigationStack {
            NavigationStack {
                browserList
            }
        } else {
            browserList
        }
    }

    private var browserList: some View {
        List {
            Section {
                PlannerNoticeBanner(
                    tone: .unknown,
                    message: "Sample data for exploring the planner. These fictional components have no current compatibility assessment or price estimate.",
                    textIdentifier: "catalogQualification"
                )
            }
            Section("Find components") {
                TextField("Search name, kind or identifier", text: Binding(
                    get: { searchText },
                    set: { newValue in
                        searchText = newValue
                        model.scheduleQuery(newValue)
                    }))
                    .autocorrectionDisabled()
                    .focused($searchFocused)
                    .onSubmit {
                        searchFocused = false
                        model.setQuery(searchText)
                    }
                    .accessibilityIdentifier("catalogSearch")
                sortControl
                Button {
                    searchFocused = false
                    model.setQuery(searchText)
                    choosingKinds = true
                } label: {
                    Label(model.filters.kinds.isEmpty ? "All component kinds" : "Kinds: \(model.filters.kinds.count) selected",
                          systemImage: "line.3.horizontal.decrease")
                }
                .accessibilityIdentifier("catalogKinds")
                if !model.filters.kinds.isEmpty {
                    Text(model.filters.kinds.sorted().map(Self.kindTitle).joined(separator: ", "))
                        .font(.subheadline)
                        .accessibilityIdentifier("catalogActiveKinds")
                }
                Button("Clear filters") {
                    searchText = ""
                    model.clearFilters()
                }
                    .disabled(model.filters.isDefault && searchText.isEmpty)
                    .accessibilityIdentifier("catalogClearFilters")
            }
            Section {
                if model.isLoading {
                    ProgressView(model.rows.isEmpty ? "Searching components…" : "Loading more components…")
                        .accessibilityIdentifier("catalogLoading")
                }
                if let notice = model.notice {
                    PlannerNoticeBanner(
                        tone: notice == .catalogChanged ? .warning : .critical,
                        message: notice.message,
                        textIdentifier: "catalogNotice"
                    )
                    if model.canRetry {
                        Button(notice == .catalogChanged ? "Reload results" : "Retry") { model.retry() }
                            .accessibilityIdentifier("catalogRetry")
                    }
                }
                if model.snapshot != nil {
                    Text("Showing \(model.rows.count) of \(model.totalCount) results")
                        .accessibilityIdentifier("catalogResultCount")
                }
                if model.rows.isEmpty && !model.isLoading && model.notice == nil {
                    Text("No components match these filters.")
                        .accessibilityIdentifier("catalogEmpty")
                }
                ForEach(model.rows) { row in
                    Button { inspected = row } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.item.title).font(.headline)
                            Text("\(Self.kindTitle(row.item.kind)) · \(row.item.version)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("catalogItem-\(row.item.id)-\(row.item.version)")
                    .accessibilityLabel("\(row.item.title), \(Self.kindTitle(row.item.kind)), version \(row.item.version). Sample component.")
                    .accessibilityHint("Opens component details")
                }
                if model.canLoadMore {
                    Button("Load more components") { model.loadMore() }
                        .accessibilityIdentifier("catalogLoadMore")
                }
            } header: { Text("Components") }
            if let snapshot = model.snapshot {
                Section("Sample catalog version") {
                    Text("\(snapshot.id) · Revision \(snapshot.revision)")
                    Text("Fixture captured \(snapshot.capturedAt)").font(.footnote)
                    Text("Compatibility and pricing remain unknown. Browsing does not change your notes or saved builds.")
                        .font(.footnote)
                }
            }
        }
        .accessibilityIdentifier("catalogList")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Demo catalog")
        .toolbar {
            Button("Reload", systemImage: "arrow.clockwise") {
                if searchText != model.filters.query {
                    model.setQuery(searchText)
                } else {
                    model.reload()
                }
            }
            .accessibilityIdentifier("catalogReload")
        }
        .task { model.loadIfNeeded() }
        .onChange(of: model.filters.query) { _, newValue in
            if searchText != newValue { searchText = newValue }
        }
        .sheet(item: $inspected) { row in CatalogPreviewDetails(row: row) }
        .sheet(isPresented: $choosingKinds) {
            NavigationStack {
                List {
                    Section {
                        ForEach(model.visibleKinds, id: \.self) { kind in
                            Toggle(Self.kindTitle(kind), isOn: Binding(
                                get: { model.filters.kinds.contains(kind) },
                                set: { model.setKind(kind, included: $0) }))
                                .toggleStyle(.switch)
                                .frame(minHeight: PlannerMetrics.minimumHitTarget)
                                .accessibilityIdentifier("catalogKind-\(kind)")
                        }
                    } footer: {
                        Text("Choose one or more kinds. When none are selected, all component kinds are included. Changes apply immediately.")
                    }
                }
                .accessibilityIdentifier("catalogKindFilters")
                .navigationTitle("Component kinds")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { choosingKinds = false }
                            .accessibilityIdentifier("catalogKindFiltersDone")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sortControl: some View {
        let picker = Picker("Sort", selection: Binding(
            get: { model.filters.sort }, set: { model.setSort($0) })) {
            ForEach(CatalogBrowserSort.allCases, id: \.self) { sort in
                Text(sort.title).tag(sort)
            }
        }
        .accessibilityIdentifier("catalogSort")
        if dynamicTypeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    static func kindTitle(_ kind: String) -> String {
        kind.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

private struct CatalogPreviewDetails: View {
    let row: CatalogBrowserRow
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Fictional sample component").font(.headline)
                    Text("Use this catalog to explore component types. Build selection is not available in this preview.")
                }
                Section("Component") {
                    LabeledContent("Name", value: row.item.title)
                    LabeledContent("Kind", value: CatalogBrowserView.kindTitle(row.item.kind))
                    LabeledContent("Version", value: row.item.version)
                    LabeledContent("Identifier", value: row.item.id)
                }
                Section("Assessment") {
                    LabeledContent("Compatibility", value: "Unknown")
                    LabeledContent("Price estimate", value: "Unknown")
                }
                Section("Pinned sample source") {
                    LabeledContent("Catalog", value: row.snapshot.id)
                    LabeledContent("Revision", value: String(row.snapshot.revision))
                    LabeledContent("Captured", value: row.snapshot.capturedAt)
                }
            }
            .accessibilityIdentifier("catalogDetailsForm")
            .navigationTitle("Component details")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
