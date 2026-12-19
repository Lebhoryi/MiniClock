import Cocoa

let bundleID = Bundle.main.bundleIdentifier ?? "com.miniclock.app"
let currentPID = ProcessInfo.processInfo.processIdentifier
let alreadyRunning = NSRunningApplication
    .runningApplications(withBundleIdentifier: bundleID)
    .contains(where: { $0.processIdentifier != currentPID })

if alreadyRunning {
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
