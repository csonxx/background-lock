import SwiftUI

/// Passwords only reach the app delegate after the user confirms the matching fields.
struct SetupDialog: View {
    enum Purpose {
        case password(String)
        case trial(String)

        @MainActor var button: String {
            switch self {
            case .password(let title): return title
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

    private var validation: String? {
        if case .trial = purpose { return nil }
        if !UnlockCode.isValid(Data(password.utf8)) { return tr("pin.length") }
        if repeated.isEmpty { return tr("pin.again") }
        if !repeated.utf8.elementsEqual(password.utf8) { return tr("pin.mismatch") }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch purpose {
            case .password:
                title("lock", tr("pin.title"))
                Text(tr("pin.saved"))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    SecureField(tr("pin.type"), text: $password)
                        .focused($focus, equals: .password)
                        .onSubmit { focus = .confirmation }
                    SecureField(tr("pin.repeat"), text: $repeated)
                        .focused($focus, equals: .confirmation)
                        .onSubmit(submit)
                    Text(validation ?? tr("pin.match"))
                        .font(.system(size: 12))
                        .foregroundStyle(validation == nil ? Color.mint : .orange)
                        .opacity(password.isEmpty && repeated.isEmpty ? 0 : 1)
                }
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .onAppear { focus = .password }
            case .trial(let code):
                title("timer", tr("trial.start"))
                Text(tr("trial.code"))
                    .foregroundStyle(.secondary)
                Text(code)
                    .font(.system(size: 35, weight: .medium, design: .rounded))
                    .monospacedDigit().tracking(6).frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                Text(tr("trial.help"))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Spacer()
                Button(tr("pin.cancel")) { finish(nil) }.keyboardShortcut(.cancelAction)
                Button(purpose.button, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validation != nil)
            }
            .controlSize(.large)
        }
        .font(.system(size: 14))
        .foregroundStyle(.white)
        .lineSpacing(3)
        .padding(28).frame(width: 392)
        .background(Color(red: 0.09, green: 0.125, blue: 0.20))
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private func title(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.blue)
            Text(title)
        }
        .font(.system(size: 21, weight: .semibold))
    }

    private func submit() {
        guard validation == nil else { return }
        switch purpose {
        case .trial(let code): finish(Data(code.utf8))
        case .password: finish(Data(password.utf8))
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
