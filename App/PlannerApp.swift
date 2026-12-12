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
            // Protection is applied to the directory and every store file, also when they already exist.
            let location = try LocalDraftLocation.prepare(directory: root)
            let opened = try DraftStore(url: location.storeURL)
            try location.protectExistingStoreFiles()
            return opened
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
