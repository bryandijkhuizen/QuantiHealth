import SwiftData
import SwiftUI
import UIKit

@main
struct VitaplateApp: App {
    private let container: ModelContainer
    @State private var health: VitaplateHealthKitService
    /// `nil` while testing or showing example data: those never reach the server.
    @State private var account: VitaplateAccount?

    init() {
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        do {
            #if DEBUG
            container = try VitaplateStore.container(inMemory: isRunningTests || SampleData.isRequested)
            if SampleData.isRequested { try SampleData.fill(container.mainContext) }
            #else
            container = try VitaplateStore.container(inMemory: isRunningTests)
            #endif
            try MealSlot.seedIfNeeded(in: container.mainContext)
        } catch {
            // Without storage the app cannot log anything, so there is nothing useful to show.
            fatalError("Could not open the Vitaplate store: \(error)")
        }
        Self.styleNavigationBar()
        #if DEBUG
        if SampleHealth.isRequested {
            _health = State(initialValue: VitaplateHealthKitService(sample: SampleHealth.snapshot()))
        } else {
            // Example data never goes to Apple Health.
            _health = State(initialValue: VitaplateHealthKitService(isEnabled: !isRunningTests && !SampleData.isRequested))
        }
        #else
        _health = State(initialValue: VitaplateHealthKitService(isEnabled: !isRunningTests))
        #endif
        #if DEBUG
        if SampleAccount.isRequested {
            _account = State(initialValue: SampleAccount.account())
        } else {
            _account = State(initialValue: isRunningTests || SampleData.isRequested ? nil : VitaplateAccount())
        }
        #else
        _account = State(initialValue: isRunningTests ? nil : VitaplateAccount())
        #endif
    }

    /// Inline titles in Inter on the ground color, without a line under the bar.
    private static func styleNavigationBar() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(named: "Ground")
        appearance.shadowColor = .clear
        let title = UIFont(name: "Inter-SemiBold", size: 17) ?? .systemFont(ofSize: 17, weight: .semibold)
        appearance.titleTextAttributes = [
            .font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: title),
            .foregroundColor: UIColor(named: "Ink") ?? .label,
        ]
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-VPGallery") {
                ComponentGallery()
            } else if SampleDatabase.isRequested {
                RootView().environment(\.foodDatabase, SampleDatabase())
            } else {
                RootView()
            }
            #else
            RootView()
            #endif
        }
        .modelContainer(container)
        .environment(health)
        .environment(account)
    }
}
