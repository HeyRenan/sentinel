import AppKit
import Foundation

extension AppStore {
    var canUnlockWithBiometrics: Bool {
        hasPassword && config.biometricUnlockEnabled && biometricsAvailable
    }

    func loadAuthPayload() -> Data? {
        if let keychainData = KeychainAuthStore.load() {
            return keychainData
        }
        guard let fileData = try? Data(contentsOf: paths.authFile) else {
            return nil
        }
        // Migrate legacy panel.auth into Keychain once available, then remove the plaintext-path dependency.
        if KeychainAuthStore.save(fileData) {
            try? FileManager.default.removeItem(at: paths.authFile)
            engine.recordExpectedAuthFileState(exists: false)
        }
        return fileData
    }

    @discardableResult
    func persistAuthPayload(_ payload: Data) -> Bool {
        if KeychainAuthStore.save(payload) {
            try? FileManager.default.removeItem(at: paths.authFile)
            engine.recordExpectedAuthFileState(exists: false)
            return true
        }
        let ok = writePrivateAtomically(payload, to: paths.authFile, permissions: 0o600)
        if ok {
            engine.recordExpectedAuthFileState(exists: true)
        }
        return ok
    }

    func completeUnlock() {
        locked = false
        awayMode = false
        failedUnlockAttempts = 0
        unlockBlockedUntil = nil
        syncEnginePresence()
        applyDockPolicy(isWindowVisible: true)
        bringToFront()
        updateLiveNetworkTimer()
    }

    func createPassword(_ pw: String) async -> String? {
        guard pw.count >= 4 else { return tr("Password must be at least 4 characters.", pt: "A senha deve ter no mínimo 4 caracteres.") }
        isAuthenticating = true
        let payload = await PasswordAuth.makeAuthPayloadAsync(password: pw)
        isAuthenticating = false
        guard let payload else { return tr("Could not hash password.", pt: "Não foi possível gerar o hash da senha.") }
        guard persistAuthPayload(payload) else { return tr("Could not save password to disk.", pt: "Não foi possível gravar a senha em disco.") }
        hasPassword = true
        completeUnlock()
        showToast(tr("Password set", pt: "Senha definida"))
        return nil
    }

    func unlock(_ pw: String) async -> Bool {
        if let blockedUntil = unlockBlockedUntil, Date() < blockedUntil {
            return false
        }
        guard !isAuthenticating else { return false }
        guard let data = loadAuthPayload() else { return false }
        isAuthenticating = true
        let check = await PasswordAuth.verifyAsync(password: pw, authData: data)
        if check.isValid {
            if check.needsUpgrade, let upgraded = await PasswordAuth.makeAuthPayloadAsync(password: pw) {
                persistAuthPayload(upgraded)
            }
            isAuthenticating = false
            completeUnlock()
            return true
        }
        isAuthenticating = false
        failedUnlockAttempts += 1
        if failedUnlockAttempts >= 3 {
            let backoffSeconds = min(30.0, pow(2.0, Double(failedUnlockAttempts - 3)))
            unlockBlockedUntil = Date().addingTimeInterval(backoffSeconds)
        }
        return false
    }

    func unlockWithBiometrics(onResult: @escaping @MainActor (Bool) -> Void) {
        guard canUnlockWithBiometrics else {
            onResult(false)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        BiometricAuth.authenticate(reason: tr("Unlock Sentinel", pt: "Desbloquear o Sentinel")) { [weak self] success in
            Task { @MainActor in
                if success {
                    self?.completeUnlock()
                }
                onResult(success)
            }
        }
    }

    func changePassword(current: String, next: String) async -> String? {
        guard next.count >= 4 else { return tr("New password must be at least 4 characters.", pt: "A nova senha deve ter no mínimo 4 caracteres.") }
        isAuthenticating = true
        defer { isAuthenticating = false }
        if hasPassword {
            guard let data = loadAuthPayload(),
                  await PasswordAuth.verifyAsync(password: current, authData: data).isValid else {
                return tr("Current password is incorrect.", pt: "Senha atual incorreta.")
            }
        }
        guard let payload = await PasswordAuth.makeAuthPayloadAsync(password: next) else {
            return tr("Could not hash password.", pt: "Não foi possível gerar o hash da senha.")
        }
        guard persistAuthPayload(payload) else {
            return tr("Could not save new password to disk.", pt: "Não foi possível gravar a nova senha em disco.")
        }
        let wasUnlocked = !locked
        hasPassword = true
        completeUnlock()
        if wasUnlocked {
            showToast(tr("Password changed", pt: "Senha alterada"))
        }
        return nil
    }

    func removePassword(current: String) async -> String? {
        guard hasPassword else { return nil }
        isAuthenticating = true
        defer { isAuthenticating = false }
        guard let data = loadAuthPayload(),
              await PasswordAuth.verifyAsync(password: current, authData: data).isValid else {
            return tr("Current password is incorrect.", pt: "Senha atual incorreta.")
        }
        let keychainDeleted = KeychainAuthStore.delete()
        var fileDeleted = true
        if FileManager.default.fileExists(atPath: paths.authFile.path) {
            do {
                try FileManager.default.removeItem(at: paths.authFile)
            } catch {
                fileDeleted = false
            }
        }
        if !keychainDeleted || !fileDeleted {
            return tr("Could not remove stored password.", pt: "Não foi possível remover a senha armazenada.")
        }
        engine.recordExpectedAuthFileState(exists: false)
        hasPassword = false
        locked = false
        failedUnlockAttempts = 0
        unlockBlockedUntil = nil
        syncEnginePresence()
        applyDockPolicy()
        updateLiveNetworkTimer()
        showToast(tr("Password removed", pt: "Senha removida"), icon: "lock.open", color: .orange)
        return nil
    }

    func lockNow() {
        guard hasPassword else { return }
        flushPendingAutoSave()
        locked = true
        syncEnginePresence()
        alertNotice = nil
        pendingConfirm = nil
        toastTask?.cancel()
        toast = nil
        stopLiveNetworkTimer()
        for window in mainWindows {
            window.orderOut(nil)
        }
        applyDockPolicy()
    }

    func handleMacScreenLockedOrSleep() {
        guard hasPassword, !locked, config.autoLockOnScreenLock else { return }
        lockNow()
    }

    func applyDockPolicy(isWindowVisible: Bool? = nil) {
        let hasVisibleWindow = isWindowVisible ?? mainWindows.contains(where: \.isVisible)
        let showAsApp = hasVisibleWindow && (!config.onboarded || authed)
        NSApp.setActivationPolicy(showAsApp ? .regular : .accessory)
        if showAsApp {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func handleMainWindowWillClose(_ closingWindow: NSWindow?) {
        guard let closingWindow, closingWindow.canBecomeMain, !(closingWindow is NSPanel) else { return }
        flushPendingAutoSave()
        let hasOtherVisibleWindow = mainWindows.contains { $0 !== closingWindow && $0.isVisible }
        applyDockPolicy(isWindowVisible: hasOtherVisibleWindow)
        if !hasOtherVisibleWindow {
            stopLiveNetworkTimer()
        }
    }

    func finishOnboarding(pw: String) async -> String? {
        config.onboarded = true
        if pw.isEmpty {
            saveConfig()
        } else {
            if let err = await createPassword(pw) {
                config.onboarded = false
                return err
            }
            saveConfig()
        }
        syncEnginePresence()
        startEngine()
        applyDockPolicy()
        return nil
    }

    func failedUnlock() {
        engine.recordFailedPanelUnlock(attemptCount: failedUnlockAttempts)
    }
}
