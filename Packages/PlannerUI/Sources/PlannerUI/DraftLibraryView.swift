import SwiftUI
import PlannerData

public struct DraftLibraryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @StateObject private var model: DraftLibraryModel
    @SceneStorage("localDraftSelection") private var restoredID = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var pendingDelete: DraftRecord?
    @State private var pendingRestore: DraftRecord?
    @State private var pendingDiscard: PendingDiscardRequest<PendingDiscardAction>?
    @FocusState private var focusedField: EditorField?
    @ScaledMetric(relativeTo: .body) private var minimumNotesHeight: CGFloat = 160
    /// False when the planner shell (#53) owns the model and edits the
    /// selected draft in Build instead of a modal sheet.
    private let presentsEditor: Bool
    /// Shown under the navigation bar, inside this view's own stack, so it sits
    /// where the shell's other sections show it.
    private let header: AnyView?

    private enum EditorField: Hashable {
        case title
        case notes
    }

    private enum PendingDiscardAction: Equatable {
        case close
        case createNew
        case open(UUID)
        case duplicate(DraftRecord)
        case changePage(forward: Bool)
    }

    public init(store: DraftStore) {
        _model = StateObject(wrappedValue: DraftLibraryModel(store: store))
        presentsEditor = true
        header = nil
    }

    init(model: DraftLibraryModel, header: AnyView? = nil) {
        _model = StateObject(wrappedValue: model)
        presentsEditor = false
        self.header = header
    }

    /// In the shell the active stack's editor stays live while Library is on
    /// screen. The model refuses to open, create, duplicate, delete or page
    /// while it has unsaved changes, so those actions are disabled and the
    /// reason is shown instead of letting a tap do nothing.
    private var blockedByUnsavedStack: Bool { !presentsEditor && model.dirty }

    private var usesCompactSheet: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }
    public var body: some View {
        Group {
            if !presentsEditor {
                NavigationStack {
                    libraryList
                }
            } else if usesCompactSheet {
                NavigationStack {
                    libraryList
                        .sheet(
                            isPresented: Binding(
                                get: { model.selected != nil },
                                set: {
                                    guard !$0 else { return }
                                    switch DraftDiscardPolicy.resolveSheetDismiss(
                                        dirty: model.dirty,
                                        busy: model.busy
                                    ) {
                                    case .ignoreBusy:
                                        break
                                    case .requestDiscard:
                                        requestDiscard(for: .close)
                                    case .closeImmediately:
                                        model.close()
                                        restoredID = ""
                                    }
                                }
                            )
                        ) {
                            withDiscardConfirmation(
                                NavigationStack {
                                    editorForm
                                }
                            )
                        }
                }
            } else {
                withDiscardConfirmation(
                    NavigationSplitView(columnVisibility: $columnVisibility) {
                        libraryList
                    } detail: {
                        if model.selected != nil {
                            NavigationStack {
                                editorForm
                            }
                        } else {
                            ContentUnavailableView {
                                Label("Select a Draft", systemImage: "square.stack.3d.up")
                            } description: {
                                Text("Choose a local draft from the sidebar or create a new draft to record stack notes and revision history.")
                            } actions: {
                                Button {
                                    requestCreateDraft()
                                } label: {
                                    Label("New draft", systemImage: "plus")
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.busy)
                                .accessibilityIdentifier("detailEmptyNewDraft")
                            }
                        }
                    }
                )
            }
        }
        .confirmationDialog(
            "Delete this local draft and all its revisions?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("Delete draft", role: .destructive) {
                if let record = pendingDelete {
                    Task { await performDelete(record) }
                }
                pendingDelete = nil
            }
        }
        .task {
            await model.refresh()
            if presentsEditor, let id = UUID(uuidString: restoredID) {
                await model.open(id: id)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                Task { await model.save() }
            }
        }
        .onChange(of: model.selected?.id) { _, id in
            restoredID = id?.uuidString ?? ""
        }
    }

    private var libraryList: some View {
        List {
            Section {
                PlannerNoticeBanner(
                    tone: .unknown,
                    message: "Local drafts only. Compatibility is unknown. Pricing is unknown. No evaluation or service connection is available.",
                    textIdentifier: "evidenceNotice"
                )
            }
            if blockedByUnsavedStack {
                Section {
                    PlannerNoticeBanner(
                        tone: .warning,
                        message: DraftLibraryModel.unsavedStackGuidance,
                        textIdentifier: "unsavedStackNotice"
                    )
                }
            }
            if let notice = model.notice {
                Section {
                    PlannerNoticeBanner(
                        tone: .critical,
                        message: notice,
                        textIdentifier: "operationNotice"
                    )
                }
            }
            if model.unreadableCount > 0 {
                Section {
                    PlannerNoticeBanner(
                        tone: .warning,
                        message: PlannerPresentationLocale(locale).text(.unreadableDraftsPreserved, count: model.unreadableCount),
                        textIdentifier: "corruptionNotice"
                    )
                }
            }
            Section("Drafts") {
                if model.pageOffset > 0 {
                    Button {
                        requestPageChange(forward: false)
                    } label: {
                        Label("Previous drafts", systemImage: "chevron.up")
                    }
                    .disabled(blockedByUnsavedStack)
                }
                if model.hasNextPage {
                    Button {
                        requestPageChange(forward: true)
                    } label: {
                        Label("More drafts", systemImage: "chevron.down")
                    }
                    .disabled(blockedByUnsavedStack)
                }
                if model.records.isEmpty {
                    ContentUnavailableView {
                        Label("No Readable Drafts", systemImage: "doc.badge.plus")
                    } description: {
                        Text("No readable drafts on this page")
                    } actions: {
                        if model.pageOffset == 0 {
                            Button {
                                requestCreateDraft()
                            } label: {
                                Label("Create Draft", systemImage: "plus")
                            }
                            .buttonStyle(.bordered)
                            .disabled(blockedByUnsavedStack)
                            .accessibilityIdentifier("emptyStateNewDraft")
                        }
                    }
                }
                ForEach(model.records, id: \.id) { record in
                    let isSelected = !usesCompactSheet && model.selected?.id == record.id
                    Button {
                        requestOpenDraft(record)
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.title.isEmpty ? "Untitled draft" : record.title)
                                    .font(.body.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                Text("Local revision \(record.revision)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if isSelected {
                                Image(systemName: model.dirty ? "circle.dashed" : "checkmark.circle.fill")
                                    .foregroundStyle(model.dirty ? PlannerStatusTone.incomplete.tintColor : Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: PlannerMetrics.minimumHitTarget - 12)
                        .contentShape(Rectangle())
                    }
                    .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : nil)
                    .accessibilityIdentifier("draft-\(record.id)")
                    .disabled(blockedByUnsavedStack)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDelete = record
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(blockedByUnsavedStack)
                        Button {
                            requestDuplicateDraft(record)
                        } label: {
                            Label("Duplicate", systemImage: "doc.on.doc")
                        }
                        .tint(.teal)
                        .disabled(blockedByUnsavedStack)
                    }
                    .contextMenu {
                        Button {
                            requestDuplicateDraft(record)
                        } label: {
                            Label("Duplicate", systemImage: "doc.on.doc")
                        }
                        .disabled(blockedByUnsavedStack)
                        Button(role: .destructive) {
                            pendingDelete = record
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(blockedByUnsavedStack)
                    }
                }
            }
        }
        .refreshable {
            await model.refresh()
        }
        .safeAreaInset(edge: .top) { header }
        .navigationTitle("Your drafts")
        .toolbar {
            if model.busy {
                ToolbarItem(placement: .status) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Working on local drafts")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("New draft", systemImage: "plus") {
                    requestCreateDraft()
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(blockedByUnsavedStack)
                .accessibilityIdentifier("newDraft")
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await model.refresh() }
                }
                .accessibilityIdentifier("refreshDrafts")
            }
        }
        .disabled(model.busy)
    }

    private var editorForm: some View {
        Form {
            Section("Draft name") {
                TextField("Draft name", text: $model.title)
                    .focused($focusedField, equals: .title)
                    .accessibilityIdentifier("draftTitle")
            }
            Section("Planning notes") {
                TextEditor(text: $model.notes)
                    .focused($focusedField, equals: .notes)
                    .frame(minHeight: minimumNotesHeight)
                    .accessibilityLabel("Planning notes")
                    .accessibilityIdentifier("draftNotes")
            }
            RevisionHistorySection(model: model, pendingRestore: $pendingRestore)
            Section {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: saveStatusTone.symbolName)
                        .foregroundStyle(saveStatusTone.tintColor)
                        .accessibilityHidden(true)
                    Text(model.dirty ? "Unsaved changes" : model.status)
                        .monospacedDigit()
                        .accessibilityIdentifier("saveStatus")
                }
                Text("Compatibility: unknown. Pricing: unknown. Saving notes does not create a validated build.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let notice = model.notice {
                    PlannerNoticeBanner(
                        tone: .critical,
                        message: notice,
                        textIdentifier: "editorNotice"
                    )
                }
            }
        }
        .accessibilityIdentifier("draftEditorForm")
        .disabled(model.busy)
        .navigationTitle("Edit local draft")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    focusedField = nil
                    if model.dirty {
                        requestDiscard(for: .close)
                    } else {
                        model.close()
                        restoredID = ""
                    }
                }
                .disabled(model.busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task { await model.save() }
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!model.dirty || model.busy)
                .accessibilityIdentifier("saveDraft")
            }
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    focusedField = nil
                }
                .accessibilityIdentifier("finishDraftEditing")
            }
            #endif
        }
        .restoreConfirmation(model: model, pendingRestore: $pendingRestore)
        .interactiveDismissDisabled(model.dirty || model.busy)
    }

    private func withDiscardConfirmation<Content: View>(_ content: Content) -> some View {
        content.confirmationDialog(
            "Discard unsaved changes?",
            isPresented: Binding(
                get: { pendingDiscard != nil },
                set: { if !$0 { pendingDiscard = nil } }
            )
        ) {
            Button("Discard changes", role: .destructive) {
                guard let request = pendingDiscard else { return }
                pendingDiscard = nil
                focusedField = nil
                switch DraftDiscardPolicy.resolveConfirmation(
                    request: request,
                    selectedID: model.selected?.id,
                    selectedTitle: model.selected?.title,
                    dirty: model.dirty,
                    busy: model.busy
                ) {
                case .ignoreBusy:
                    break
                case .closeAndExecute(let action):
                    model.close()
                    restoredID = ""
                    Task { await executeAfterDiscard(action) }
                case .reprompt(let updated):
                    pendingDiscard = updated
                case .executeWithoutClosing(let action):
                    Task { await executeAfterDiscard(action) }
                }
            }
            .disabled(model.busy)
        } message: {
            if let request = pendingDiscard {
                Text("Your unsaved edits to \"\(request.dirtyDraftTitle)\" will be lost.")
            }
        }
    }

    private var saveStatusTone: PlannerStatusTone {
        if model.dirty { return .incomplete }
        if model.lastSaveFailed { return .critical }
        return .checked
    }

    private func requestDiscard(for action: PendingDiscardAction) {
        pendingDiscard = DraftDiscardPolicy.makeRequest(
            selectedID: model.selected?.id,
            selectedTitle: model.selected?.title,
            busy: model.busy,
            action: action
        )
    }

    private func requestCreateDraft() {
        if model.dirty {
            requestDiscard(for: .createNew)
        } else {
            Task { await model.create() }
        }
    }

    private func requestOpenDraft(_ record: DraftRecord) {
        if model.selected?.id == record.id && !usesCompactSheet {
            return
        }
        if model.dirty {
            requestDiscard(for: .open(record.id))
        } else {
            Task { await model.open(record) }
        }
    }

    private func requestDuplicateDraft(_ record: DraftRecord) {
        if model.dirty {
            requestDiscard(for: .duplicate(record))
        } else {
            Task { await model.duplicate(record) }
        }
    }

    private func requestPageChange(forward: Bool) {
        if model.dirty {
            requestDiscard(for: .changePage(forward: forward))
        } else {
            Task { await model.changePage(forward: forward) }
        }
    }

    private func performDelete(_ record: DraftRecord) async {
        if model.dirty && model.selected?.id == record.id {
            model.close()
            restoredID = ""
        }
        await model.delete(record)
    }

    private func executeAfterDiscard(_ action: PendingDiscardAction) async {
        switch action {
        case .close:
            break
        case .createNew:
            await model.create()
        case .open(let id):
            await model.open(id: id)
        case .duplicate(let record):
            await model.duplicate(record)
        case .changePage(let forward):
            await model.changePage(forward: forward)
        }
    }
}

/// Paged saved revisions of the selected draft and explicit restoration. Used
/// by the standalone editor sheet and by Build's Revision history screen, so
/// both keep the same guards: no restore over unsaved input, storage checks
/// the selected revision, and every restore is confirmed first.
struct RevisionHistorySection: View {
    @Environment(\.locale) private var locale
    @ObservedObject var model: DraftLibraryModel
    @Binding var pendingRestore: DraftRecord?

    var body: some View {
        Section("Revision history") {
            Button("Load saved revisions") { Task { await model.loadHistory() } }
                .accessibilityIdentifier("loadRevisions")
            if model.historyOffset > 0 {
                Button("Newer revisions") { Task { await model.loadHistory(offset: model.historyOffset - DraftLibraryModel.pageSize) } }
            }
            if model.hasOlderRevisions {
                Button("Older revisions") { Task { await model.loadHistory(offset: model.historyOffset + DraftLibraryModel.pageSize) } }
            }
            if model.unreadableRevisions > 0 {
                Text(verbatim: PlannerPresentationLocale(locale).text(.unreadableRevisionsPreserved, count: model.unreadableRevisions))
            }
            ForEach(model.revisions, id: \.revision) { revision in
                VStack(alignment: .leading) {
                    Text("Local revision \(revision.revision)")
                    Text(revision.title).font(.caption)
                    if let source = revision.restoredFrom {
                        Text("Restored from local revision \(source)").font(.caption)
                    }
                    if revision.revision < (model.selected?.revision ?? 0) {
                        Button("Restore revision \(revision.revision)") { pendingRestore = revision }
                            .disabled(model.dirty)
                    }
                }
            }
            Text("Restoration creates a new local revision and keeps later saved revisions. Save or discard unsaved changes first. Historical notes are not current compatibility or pricing evidence.")
        }
    }
}

extension View {
    @MainActor func restoreConfirmation(model: DraftLibraryModel, pendingRestore: Binding<DraftRecord?>) -> some View {
        confirmationDialog("Restore this saved revision as a new local revision?",
                           isPresented: Binding(get: { pendingRestore.wrappedValue != nil },
                                                set: { if !$0 { pendingRestore.wrappedValue = nil } })) {
            Button("Restore revision") {
                if let revision = pendingRestore.wrappedValue { Task { await model.restore(revision) } }
                pendingRestore.wrappedValue = nil
            }
        }
    }
}
