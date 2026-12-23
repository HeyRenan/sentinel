import SwiftUI

struct OnboardingView: View {
    @ObservedObject var store: AppStore
    @State private var password = ""
    @State private var confirmation = ""
    @State private var errorMessage = ""
    @FocusState private var focusedField: Field?

    private enum Field { case password, confirmation }

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Space.xl) {
                VStack(spacing: DS.Space.sm) {
                    AppLogo(size: 64)
                    Text(tr("Welcome to Sentinel", pt: "Bem-vindo ao Sentinel"))
                        .font(.title2.weight(.semibold))
                    Text(tr("Lightweight, native Away Guard and endpoint security monitor for macOS.", pt: "Monitoramento nativo e ultraleve de postura, persistência e rede no macOS."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                SurfaceCard(padding: DS.Space.lg) {
                    VStack(alignment: .leading, spacing: DS.Space.md) {
                        SectionHeader(tr("How it works", pt: "Como funciona"))
                        featureRow(icon: "bolt.shield", title: tr("Single native process", pt: "Processo único nativo"), detail: tr("Runs directly in the menu bar in pure Swift — no Python, no root daemon.", pt: "Roda direto na barra de menus em Swift nativo, sem Python e sem privilégios root."))
                        featureRow(icon: "checkmark.seal", title: tr("Persistence & signatures", pt: "Persistência e assinatura"), detail: tr("Watches LaunchAgents, LaunchDaemons, /etc/hosts, and SSH keys via kqueue with code-signature verification.", pt: "Observa LaunchAgents, LaunchDaemons, /etc/hosts e chaves SSH via kqueue com validação de assinatura digital."))
                        featureRow(icon: "lock.shield", title: tr("Hash-chained audit log", pt: "Auditoria encadeada"), detail: tr("Records critical events in a 100% local SHA-256 chain verifiable at any time.", pt: "Registra eventos críticos em cadeia SHA-256 100% local, verificável a qualquer momento."))
                    }
                }
                .frame(maxWidth: 520)

                SurfaceCard(padding: DS.Space.lg) {
                    VStack(alignment: .leading, spacing: DS.Space.md) {
                        SectionHeader(tr("Panel password (optional)", pt: "Senha do painel (opcional)"))
                        Text(tr("Add a local password with Touch ID support to protect access to the dashboard.", pt: "Adicione uma senha local com suporte a Touch ID para proteger o acesso ao painel."))
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        SecureField(tr("Password (min 4 characters)", pt: "Senha (mínimo 4 caracteres)"), text: $password)
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedField, equals: .password)
                            .onSubmit { focusedField = .confirmation }
                        SecureField(tr("Confirm password", pt: "Confirmar senha"), text: $confirmation)
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedField, equals: .confirmation)
                            .onSubmit(submit)

                        if !errorMessage.isEmpty {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .frame(maxWidth: 520)

                HStack(spacing: DS.Space.md) {
                    Button(tr("Continue without password", pt: "Continuar sem senha")) {
                        errorMessage = ""
                        Task {
                            if let err = await store.finishOnboarding(pw: "") {
                                errorMessage = err
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(store.isAuthenticating)

                    Button(action: submit) {
                        if store.isAuthenticating {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(tr("Setting up...", pt: "Configurando..."))
                            }
                            .frame(minWidth: 168)
                        } else {
                            Text(tr("Set password & start", pt: "Definir senha e iniciar"))
                                .frame(minWidth: 168)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || confirmation.isEmpty || store.isAuthenticating)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { focusedField = .password }
    }

    private func featureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: DS.Space.md) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func submit() {
        guard password.count >= 4 else {
            errorMessage = tr("Password must be at least 4 characters.", pt: "A senha deve ter no mínimo 4 caracteres.")
            return
        }
        guard password == confirmation else {
            errorMessage = tr("Passwords do not match.", pt: "As senhas digitadas não conferem.")
            return
        }
        errorMessage = ""
        let pw = password
        Task {
            if let err = await store.finishOnboarding(pw: pw) {
                errorMessage = err
            }
        }
    }
}
