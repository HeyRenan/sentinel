import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var lockObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var mountObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = AppStore.shared
        store.applyDockPolicy()
        if !store.config.onboarded {
            DispatchQueue.main.async {
                store.openMainWindow()
            }
        }

        let dist = DistributedNotificationCenter.default()
        lockObserver = dist.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppStore.shared.handleMacScreenLockedOrSleep()
            }
        }

        unlockObserver = dist.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppStore.shared.engine.recordScreenUnlocked()
            }
        }

        let ws = NSWorkspace.shared.notificationCenter
        sleepObserver = ws.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppStore.shared.handleMacScreenLockedOrSleep()
            }
        }

        wakeObserver = ws.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if AppStore.shared.engineRunning {
                    AppStore.shared.engine.recordSystemWake()
                    AppStore.shared.engine.refreshNow()
                }
            }
        }

        mountObserver = ws.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { note in
            let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated {
                guard let url else { return }
                let vals = try? url.resourceValues(forKeys: [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeNameKey])
                let isRemovable = vals?.volumeIsRemovable ?? false
                let isEjectable = vals?.volumeIsEjectable ?? false
                let isExternal = (vals?.volumeIsInternal == false)
                guard isRemovable || isEjectable || isExternal else { return }
                let name = vals?.volumeName ?? url.lastPathComponent
                AppStore.shared.engine.recordExternalVolumeMounted(name: name, path: url.path)
            }
        }

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppStore.shared.refreshEnvironmentState()
            }
        }

        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { note in
            MainActor.assumeIsolated {
                let closingWindow = note.object as? NSWindow
                AppStore.shared.handleMainWindowWillClose(closingWindow)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let dist = DistributedNotificationCenter.default()
        if let lockObserver { dist.removeObserver(lockObserver) }
        if let unlockObserver { dist.removeObserver(unlockObserver) }

        let ws = NSWorkspace.shared.notificationCenter
        if let sleepObserver { ws.removeObserver(sleepObserver) }
        if let wakeObserver { ws.removeObserver(wakeObserver) }
        if let mountObserver { ws.removeObserver(mountObserver) }

        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }

        MainActor.assumeIsolated {
            AppStore.shared.flushPendingAutoSave()
            AppStore.shared.stopLiveNetworkTimer()
            AppStore.shared.stopEngine()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if flag {
                AppStore.shared.bringToFront()
            } else {
                AppStore.shared.openMainWindow()
            }
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
