import SwiftData
import SwiftUI

@main
struct VitaplateApp: App {
    private let container: ModelContainer

    init() {
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        do {
            container = try VitaplateStore.container(inMemory: isRunningTests)
            try MealSlot.seedIfNeeded(in: container.mainContext)
        } catch {
            // Without storage the app cannot log anything, so there is nothing useful to show.
            fatalError("Could not open the Vitaplate store: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-VPGallery") {
                ComponentGallery()
            } else {
                RootView()
            }
            #else
            RootView()
            #endif
        }
        .modelContainer(container)
    }
}
