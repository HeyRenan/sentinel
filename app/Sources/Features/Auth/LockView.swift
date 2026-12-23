import AppKit
import SwiftUI

struct LockView: View {
    @ObservedObject var store: AppStore
    @State private var password = ""
    @State private var errorMessage = ""
    @State private var shakePhase: CGFloat = 0
    @State private var blockedSeconds = 0
    @State private var countdownTask: Task<Void, Never>? = nil
    @FocusState private var isFocused: Bool

    var body: some View {
        let blocked = blockedSeconds > 0

        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 22) {
                    // Brand header
                    VStack(spacing: 12) {
                        AppLogo(size: 76)

                        VStack(spacing: 4) {
                            Text("Sentinel")
                                .font(.title2.weight(.semibold))
                            Text(tr("Panel locked", pt: "Painel bloqueado"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Unified macOS-style password input + Touch ID
                    VStack(spacing: 12) {
                        passwordInput(blocked: blocked)
                            .modifier(ShakeEffect(animatableData: shakePhase))

                        if store.canUnlockWithBiometrics {
                            Button {
                                triggerBiometrics()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "touchid")
                                        .font(.callout)
                                    Text(tr("Unlock with Touch ID", pt: "Desbloquear com Touch ID"))
                                        .font(.callout.weight(.medium))
                                }
                                .frame(width: 280, height: 34)
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isAuthenticating)
                        }

                        feedbackLine(blockedSeconds: blockedSeconds)
                            .frame(height: 18)
                    }
                }
                .offset(y: -14)

                Spacer()

                // Subtle background-engine status footer
                HStack(spacing: 6) {
                    StatusDot(color: store.engineRunning ? .green : .orange, size: 6)
                    Text(store.engineRunning ? tr("Monitoring active in background", pt: "Monitoramento ativo em segundo plano") : tr("Monitoring paused", pt: "Monitoramento pausado"))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.bottom, 18)
            }
            .padding(.horizontal, DS.Space.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            syncCountdown()
            isFocused = true
            DispatchQueue.main.async {
                isFocused = true
            }
        }
        .onDisappear {
            countdownTask?.cancel()
            countdownTask = nil
        }
        .onChange(of: store.unlockBlockedUntil) { _, _ in
            syncCountdown()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isFocused = true
        }
    }

    private func passwordInput(blocked: Bool) -> some View {
        let canSubmit = !password.isEmpty && !blocked && !store.isAuthenticating
        let hasError = !errorMessage.isEmpty || blocked

        return HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.leading, 4)

            SecureField(tr("Enter your password", pt: "Digite sua senha"), text: $password)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($isFocused)
                .disabled(blocked || store.isAuthenticating)
                .onSubmit {
                    if canSubmit {
                        attemptUnlock()
                    }
                }
                .onChange(of: password) { _, newValue in
                    if !newValue.isEmpty && !errorMessage.isEmpty {
                        errorMessage = ""
                    }
                }

            if store.isAuthenticating {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 2)
            } else {
                Button {
                    attemptUnlock()
                } label: {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(canSubmit ? Color.accentColor : Color.secondary.opacity(0.35))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
                .help(tr("Unlock", pt: "Desbloquear"))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 280, height: 38)
        .background(
            Color(nsColor: .textBackgroundColor),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    hasError
                        ? Color.red.opacity(0.6)
                        : (isFocused ? Color.accentColor.opacity(0.75) : DS.borderColor),
                    lineWidth: isFocused || hasError ? 1.25 : 0.75
                )
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 1)
    }

    @ViewBuilder
    private func feedbackLine(blockedSeconds: Int) -> some View {
        if blockedSeconds > 0 {
            Text(tr("Too many attempts · wait \(blockedSeconds)s", pt: "Muitas tentativas · aguarde \(blockedSeconds)s"))
                .font(.caption)
                .foregroundStyle(.orange)
        } else if !errorMessage.isEmpty {
            Text(errorMessage)
                .font(.caption)
                .foregroundStyle(.red)
        } else {
            EmptyView()
        }
    }

    private func remainingBlockSeconds(at now: Date = Date()) -> Int {
        guard let blockedUntil = store.unlockBlockedUntil else { return 0 }
        let remaining = blockedUntil.timeIntervalSince(now)
        return remaining > 0 ? Int(ceil(remaining)) : 0
    }

    private func syncCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        let remaining = remainingBlockSeconds()
        blockedSeconds = remaining
        guard remaining > 0 else { return }

        countdownTask = Task { @MainActor in
            while !Task.isCancelled {
                let left = remainingBlockSeconds()
                blockedSeconds = left
                if left <= 0 {
                    isFocused = true
                    break
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func attemptUnlock() {
        let remaining = remainingBlockSeconds()
        blockedSeconds = remaining
        if remaining > 0 {
            password = ""
            errorMessage = tr("Wait \(remaining)s before trying again.", pt: "Aguarde \(remaining)s para tentar novamente.")
            triggerShake()
            syncCountdown()
            return
        }
        let candidate = password
        password = ""
        errorMessage = ""
        Task {
            let ok = await store.unlock(candidate)
            if !ok {
                store.failedUnlock()
                errorMessage = tr("Incorrect password.", pt: "Senha incorreta.")
                syncCountdown()
                triggerShake()
                isFocused = true
            }
        }
    }

    private func triggerShake() {
        withAnimation(.easeInOut(duration: 0.36)) {
            shakePhase += 1
        }
    }

    private func triggerBiometrics() {
        errorMessage = ""
        store.unlockWithBiometrics { success in
            if !success {
                errorMessage = tr("Touch ID canceled or unavailable.", pt: "Touch ID cancelado ou indisponível.")
            }
        }
    }
}

private struct ShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let translation = sin(animatableData * .pi * 4) * 7
        return ProjectionTransform(CGAffineTransform(translationX: translation, y: 0))
    }
}
