import SwiftUI

struct PasswordSheet: View {
    enum Mode: Int, Identifiable {
        case create
        case change
        case remove

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .create: return tr("Set panel password", pt: "Definir senha do painel")
            case .change: return tr("Change password", pt: "Alterar senha")
            case .remove: return tr("Remove password", pt: "Remover senha")
            }
        }

        var subtitle: String {
            switch self {
            case .create: return tr("Minimum 4 characters. Protects local access to the dashboard.", pt: "Mínimo de 4 caracteres. Protege o acesso local ao painel.")
            case .change: return tr("Enter your current password and choose a new one.", pt: "Informe sua senha atual e defina uma nova senha.")
            case .remove: return tr("Disables the lock screen. Away Guard will still follow your work schedule.", pt: "Desativa a tela de bloqueio. A vigilância de ausência continua seguindo seu expediente.")
            }
        }

        var confirmTitle: String {
            switch self {
            case .create: return tr("Set password", pt: "Definir senha")
            case .change: return tr("Change password", pt: "Alterar senha")
            case .remove: return tr("Remove password", pt: "Remover senha")
            }
        }
    }

    let mode: Mode
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var nextPassword = ""
    @State private var confirmation = ""
    @State private var errorMessage = ""
    @FocusState private var focusedField: Field?

    private enum Field { case current, next, confirm }

    private var canSubmit: Bool {
        guard !store.isAuthenticating else { return false }
        switch mode {
        case .create: return !nextPassword.isEmpty && !confirmation.isEmpty
        case .change: return !currentPassword.isEmpty && !nextPassword.isEmpty && !confirmation.isEmpty
        case .remove: return !currentPassword.isEmpty
        }
    }

    var body: some View {
        SheetScaffold(title: mode.title, subtitle: mode.subtitle, width: 420) {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                if mode != .create {
                    SecureField(tr("Current password", pt: "Senha atual"), text: $currentPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .current)
                        .onSubmit {
                            if mode == .remove { submit() } else { focusedField = .next }
                        }
                }

                if mode != .remove {
                    SecureField(tr("New password (min 4 characters)", pt: "Nova senha (mínimo 4 caracteres)"), text: $nextPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .next)
                        .onSubmit { focusedField = .confirm }
                    SecureField(tr("Confirm new password", pt: "Confirmar nova senha"), text: $confirmation)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .confirm)
                        .onSubmit(submit)
                }

                if !errorMessage.isEmpty {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(DS.Space.lg)
        } footer: {
            Spacer()
            Button(tr("Cancel", pt: "Cancelar")) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(store.isAuthenticating)

            Button(role: mode == .remove ? .destructive : nil, action: submit) {
                if store.isAuthenticating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(tr("Working...", pt: "Processando..."))
                    }
                } else {
                    Text(mode.confirmTitle)
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
        .onAppear {
            focusedField = (mode == .create) ? .next : .current
        }
    }

    private func submit() {
        guard canSubmit else { return }
        errorMessage = ""
        switch mode {
        case .create:
            guard nextPassword.count >= 4 else {
                errorMessage = tr("Password must be at least 4 characters.", pt: "A senha deve ter no mínimo 4 caracteres.")
                return
            }
            guard nextPassword == confirmation else {
                errorMessage = tr("Passwords do not match.", pt: "As senhas digitadas não conferem.")
                return
            }
            let pw = nextPassword
            Task {
                if let err = await store.createPassword(pw) {
                    errorMessage = err
                } else {
                    dismiss()
                }
            }

        case .change:
            guard nextPassword.count >= 4 else {
                errorMessage = tr("New password must be at least 4 characters.", pt: "A nova senha deve ter no mínimo 4 caracteres.")
                return
            }
            guard nextPassword == confirmation else {
                errorMessage = tr("Passwords do not match.", pt: "As senhas digitadas não conferem.")
                return
            }
            let cur = currentPassword
            let nxt = nextPassword
            Task {
                if let err = await store.changePassword(current: cur, next: nxt) {
                    errorMessage = err
                } else {
                    dismiss()
                }
            }

        case .remove:
            let cur = currentPassword
            Task {
                if let err = await store.removePassword(current: cur) {
                    errorMessage = err
                } else {
                    dismiss()
                }
            }
        }
    }
}
