import SwiftUI

/// Passwords only reach the app delegate after the user confirms the matching fields.
struct SetupDialog: View {
    enum Purpose {
        case password(String)
        case changePassword
        case trial(String)

        var changingPassword: Bool {
            if case .changePassword = self { return true }
            return false
        }

        @MainActor var button: String {
            switch self {
            case .password(let title): return title
            case .changePassword: return tr("pin.saveNew")
            case .trial: return tr("trial.go")
            }
        }
    }

    let purpose: Purpose
    let finish: (Data?) -> Void
    @State private var password = ""
    @State private var repeated = ""
    @FocusState private var focus: Field?
    private enum Field { case password, confirmation }

    private var confirmationPrompt: String {
        tr(purpose.changingPassword ? "pin.repeatNew" : "pin.again")
    }

    private var validation: String? {
        if case .trial = purpose { return nil }
        if !UnlockCode.isValid(Data(password.utf8)) { return tr("pin.length") }
        if repeated.isEmpty { return confirmationPrompt }
        if !repeated.utf8.elementsEqual(password.utf8) { return tr("pin.mismatch") }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            switch purpose {
            case .password, .changePassword:
                let changing = purpose.changingPassword
                title("lock.fill", tr(changing ? "pin.changeTitle" : "pin.title"))
                Text(tr("pin.saved"))
                    .foregroundStyle(Veil.dim)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 14) {
                    passwordField(.password, title: tr(changing ? "pin.new" : "pin.type"), value: $password)
                    passwordField(.confirmation, title: tr(changing ? "pin.repeatNew" : "pin.repeat"), value: $repeated)
                }
                .onAppear { focus = .password }
                ZStack(alignment: .leading) {
                    if password.isEmpty && repeated.isEmpty {
                        Divider()
                    } else {
                        Label(validation ?? tr("pin.match"),
                              systemImage: validation == nil ? "checkmark.circle.fill" : "info.circle")
                            .foregroundStyle(validation == nil ? Veil.mint : Veil.gold)
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .frame(minHeight: 17)
            case .trial(let code):
                title("timer", tr("trial.start"))
                Text(tr("trial.code"))
                    .foregroundStyle(Veil.dim)
                Text(code)
                    .font(.system(size: 35, weight: .medium, design: .rounded))
                    .monospacedDigit().tracking(6).frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .foregroundStyle(Veil.accent)
                    .insetControl(Veil.blue.opacity(0.105), radius: 12)
                Text(tr("trial.help"))
                    .font(.system(size: 13)).foregroundStyle(Veil.dim)
            }
            HStack(spacing: 12) {
                Spacer()
                Button(tr("pin.cancel")) { finish(nil) }
                    .buttonStyle(ActionStyle(primary: false, compact: true)).keyboardShortcut(.cancelAction)
                Button(purpose.button, action: submit)
                    .buttonStyle(ActionStyle(primary: true, compact: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(validation != nil)
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(.white)
        .lineSpacing(3)
        .padding(28).frame(width: 392)
        .background(Veil.canvas)
        .environment(\.locale, Localization.shared.locale)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private func passwordField(_ field: Field, title: String, value: Binding<String>) -> some View {
        let isFocused = focus == field
        return VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 14, weight: .semibold))
            HStack(spacing: 12) {
                Image(systemName: field == .password ? "key.fill" : "checkmark.shield")
                    .frame(width: 18)
                    .foregroundStyle(isFocused ? Veil.accent : Veil.dim)
                    .accessibilityHidden(true)
                let prompt = field == .password ? tr("pin.placeholder") : confirmationPrompt
                SecureField(title, text: value, prompt: Text(prompt).foregroundColor(Veil.dim))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($focus, equals: field)
                    .onSubmit {
                        if field == .password { focus = .confirmation }
                        else { submit() }
                    }
            }
            .padding(.horizontal, 13).frame(height: 46)
            .background(isFocused ? Veil.blue.opacity(0.13) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isFocused ? Veil.accent : Veil.dim.opacity(0.5), lineWidth: isFocused ? 2 : 1)
                .allowsHitTesting(false))
            .contentShape(Rectangle())
            .onTapGesture { focus = field }
        }
    }

    private func title(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            SymbolTile(symbol: symbol, tint: Veil.accent)
            Text(title)
        }
        .font(.system(size: 21, weight: .semibold))
    }

    private func submit() {
        guard validation == nil else { return }
        switch purpose {
        case .trial(let code): finish(Data(code.utf8))
        case .password, .changePassword: finish(Data(password.utf8))
        }
    }

    func makePanel() -> NSPanel {
        let host = NSHostingView(rootView: self)
        host.safeAreaRegions = []
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = host
        return panel
    }
}
