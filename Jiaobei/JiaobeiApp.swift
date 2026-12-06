import SwiftUI

@main
struct JiaobeiApp: App {
    @UIApplicationDelegateAdaptor(JiaobeiAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
