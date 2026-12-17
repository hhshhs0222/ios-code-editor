import SwiftUI

@main
struct IOSCodeEditorApp: App {
    @StateObject private var qemu = QEMUController()

    init() {
        MSTCrashLog.install()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(qemu)
                .preferredColorScheme(.dark)
                .statusBarHidden(false)
        }
    }
}
