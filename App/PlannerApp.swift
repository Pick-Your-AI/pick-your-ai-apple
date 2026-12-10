import SwiftUI
import PlannerData
import PlannerUI

@main
struct PlannerApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: DraftStore? = Self.openStore()

    private static func openStore() -> DraftStore? {
        do {
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent("LocalDrafts", isDirectory: true)
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
            return try DraftStore(url: root.appendingPathComponent("drafts.sqlite"))
        } catch {
            return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let store {
                    DraftLibraryView(store: store)
                } else {
                    ContentUnavailableView {
                        Label("Local Storage Unavailable", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text("Your existing data has not been reset. Unlock the device, check available storage, and try again.")
                    } actions: {
                        Button("Try Again") {
                            store = Self.openStore()
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("retryLocalStorage")
                    }
                    .accessibilityIdentifier("storageUnavailable")
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && store == nil {
                    store = Self.openStore()
                }
            }
        }
    }
}
