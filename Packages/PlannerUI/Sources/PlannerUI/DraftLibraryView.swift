import SwiftUI
import PlannerData

public struct DraftLibraryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: DraftLibraryModel
    @SceneStorage("localDraftSelection") private var restoredID = ""
    @State private var pendingDelete: DraftRecord?
    @State private var pendingRestore: DraftRecord?
    @State private var confirmDiscard = false
    /// False when the planner shell (#53) owns the model and edits the
    /// selected draft in Build instead of a modal sheet.
    private let presentsEditor: Bool
    /// Shown under the navigation bar, inside this view's own stack, so it sits
    /// where the shell's other sections show it.
    private let header: AnyView?
    public init(store: DraftStore) {
        _model = StateObject(wrappedValue: DraftLibraryModel(store: store)); presentsEditor = true; header = nil
    }
    init(model: DraftLibraryModel, header: AnyView? = nil) {
        _model = StateObject(wrappedValue: model); presentsEditor = false; self.header = header
    }
    /// In the shell the active stack's editor stays live while Library is on
    /// screen. The model refuses to open, create, duplicate, delete or page
    /// while it has unsaved changes, so those actions are disabled and the
    /// reason is shown instead of letting a tap do nothing.
    private var blockedByUnsavedStack: Bool { !presentsEditor && model.dirty }
    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Local drafts only. Compatibility is unknown. Pricing is unknown. No evaluation or service connection is available.")
                        .accessibilityIdentifier("evidenceNotice")
                }
                if blockedByUnsavedStack {
                    Text(DraftLibraryModel.unsavedStackGuidance)
                        .accessibilityIdentifier("unsavedStackNotice")
                }
                if let notice = model.notice { Text(notice).foregroundStyle(.red).accessibilityIdentifier("operationNotice") }
                if model.unreadableCount > 0 {
                    Text("\(model.unreadableCount) unreadable drafts were preserved in storage. They have not been deleted.")
                        .accessibilityIdentifier("corruptionNotice")
                }
                Section("Drafts") {
                    if model.pageOffset > 0 {
                        Button("Previous drafts") { Task { await model.changePage(forward: false) } }
                            .disabled(blockedByUnsavedStack)
                    }
                    if model.hasNextPage {
                        Button("More drafts") { Task { await model.changePage(forward: true) } }
                            .disabled(blockedByUnsavedStack)
                    }
                    if model.records.isEmpty { Text("No readable drafts on this page") }
                    ForEach(model.records, id: \.id) { record in
                        Button { Task { await model.open(record) } } label: {
                            VStack(alignment: .leading) {
                                Text(record.title.isEmpty ? "Untitled draft" : record.title)
                                Text("Local revision \(record.revision)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("draft-\(record.id)")
                        .disabled(blockedByUnsavedStack)
                        .contextMenu {
                            Button("Duplicate") { Task { await model.duplicate(record) } }
                                .disabled(blockedByUnsavedStack)
                            Button("Delete", role: .destructive) { pendingDelete = record }
                                .disabled(blockedByUnsavedStack)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top) { header }
            .navigationTitle("Your drafts")
            .toolbar {
                Button("New draft", systemImage: "plus") { Task { await model.create() } }
                    .disabled(blockedByUnsavedStack)
                    .accessibilityIdentifier("newDraft")
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
            }
            .disabled(model.busy)
            .confirmationDialog("Delete this local draft and all its revisions?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
                Button("Delete draft", role: .destructive) {
                    if let record = pendingDelete { Task { await model.delete(record) } }
                    pendingDelete = nil
                }
            }
            .sheet(isPresented: Binding(get: { presentsEditor && model.selected != nil }, set: { if !$0 { model.close(); restoredID = "" } })) { editor }
            .task {
                await model.refresh()
                if presentsEditor, let id = UUID(uuidString: restoredID) { await model.open(id: id) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { Task { await model.save() } }
            }
            .onChange(of: model.selected?.id) { _, id in restoredID = id?.uuidString ?? "" }
        }
    }
    private var editor: some View {
        NavigationStack {
            Form {
                Section("Draft name") {
                    TextField("Draft name", text: $model.title).accessibilityIdentifier("draftTitle")
                }
                Section("Planning notes") {
                    TextEditor(text: $model.notes).frame(minHeight: 160)
                        .accessibilityLabel("Planning notes").accessibilityIdentifier("draftNotes")
                }
                RevisionHistorySection(model: model, pendingRestore: $pendingRestore)
                Section {
                    Text(model.dirty ? "Unsaved changes" : model.status).accessibilityIdentifier("saveStatus")
                    Text("Compatibility: unknown. Pricing: unknown. Saving notes does not create a validated build.")
                    if let notice = model.notice { Text(notice).foregroundStyle(.red) }
                }
            }
            .disabled(model.busy)
            .navigationTitle("Edit local draft")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if model.dirty { confirmDiscard = true } else { model.close(); restoredID = "" }
                    }.disabled(model.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await model.save() } }
                        .disabled(!model.dirty || model.busy).accessibilityIdentifier("saveDraft")
                }
            }
            .restoreConfirmation(model: model, pendingRestore: $pendingRestore)
            .interactiveDismissDisabled(model.dirty || model.busy)
            .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard) {
                Button("Discard changes", role: .destructive) { model.close(); restoredID = "" }
            }
        }
    }
}

/// Paged saved revisions of the selected draft and explicit restoration. Used
/// by the standalone editor sheet and by Build's Revision history screen, so
/// both keep the same guards: no restore over unsaved input, storage checks
/// the selected revision, and every restore is confirmed first.
struct RevisionHistorySection: View {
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
                Text("\(model.unreadableRevisions) unreadable revisions were preserved.")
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
