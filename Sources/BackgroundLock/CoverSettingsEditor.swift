import SwiftUI

struct CoverSettingsEditor: View {
    enum Kind { case rescue, idle }
    let kind: Kind
    let finish: (CoverSettings?) -> Void
    @State private var draft: CoverSettings
    @State private var minutes: String

    init(kind: Kind, settings: CoverSettings, finish: @escaping (CoverSettings?) -> Void) {
        self.kind = kind
        self.finish = finish
        _draft = State(initialValue: settings)
        _minutes = State(initialValue: String(settings.idleMinutes))
    }

    private var selection: CoverSettings? {
        var result = draft
        if kind == .idle {
            guard let value = Int(minutes) else { return nil }
            result.idleMinutes = value
        }
        return result.isValid ? result : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                SymbolTile(symbol: kind == .rescue ? "lifepreserver" : "timer",
                           tint: kind == .rescue ? Veil.lilac : Veil.accent)
                Text(tr(kind == .rescue ? "cover.rescue" : "cover.idle"))
                    .font(.system(size: 17, weight: .semibold))
            }
            if kind == .rescue { shortcutEditor } else { idleEditor }
            Divider()
            HStack {
                Button(tr("cover.reset")) {
                    let original = CoverSettings()
                    if kind == .idle {
                        minutes = String(original.idleMinutes)
                    } else {
                        draft.flags = original.flags
                        draft.key = nil
                        draft.holdSeconds = original.holdSeconds
                    }
                }.buttonStyle(.plain).foregroundStyle(Veil.accent)
                Spacer()
                Button(tr("pin.cancel")) { finish(nil) }
                    .buttonStyle(ActionStyle(primary: false, compact: true)).keyboardShortcut(.cancelAction)
                Button(tr("pin.save")) { if let selection { finish(selection) } }
                    .buttonStyle(ActionStyle(primary: true, compact: true)).keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .font(.system(size: 13.5))
        .foregroundStyle(Veil.text)
        .tint(Veil.blue)
        .frame(width: 348, alignment: .leading)
        .padding(20).background(Veil.surface)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, Localization.shared.locale)
    }

    private var shortcutEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(CoverSettings.modifiers, id: \.symbol) { modifier in
                    let active = draft.flags.contains(modifier.flag)
                    Button {
                        draft.flags.formSymmetricDifference(modifier.flag)
                    } label: {
                        Text(modifier.symbol)
                            .font(.system(size: 20, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .foregroundStyle(active ? Veil.background : .white)
                            .background(active ? Veil.accent : .white.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle()).pointerHighlight()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Picker(tr("cover.extraKey"), selection: $draft.key) {
                Text(tr("cover.noKey")).tag(CGKeyCode?.none)
                ForEach(CoverSettings.keys, id: \.code) { item in
                    Text(verbatim: item.symbol).tag(Optional(item.code))
                }
            }.pickerStyle(.menu).buttonStyle(.borderless).tint(Veil.accent)
            Stepper(value: $draft.holdSeconds, in: CoverSettings.holdRange) {
                HStack {
                    Text(tr("cover.hold"))
                    Spacer()
                    Text(tr("time.seconds", draft.holdSeconds)).monospacedDigit()
                }
            }
            Text(selection == nil ? tr("cover.keyHint") : draft.rescueLabel)
                .foregroundStyle(selection == nil ? Color.orange : Veil.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var idleEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach([1, 5, 10, 15, 30, 60], id: \.self) { value in
                    Button {
                        minutes = String(value)
                    } label: {
                        Text(String(value))
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 31)
                            .foregroundStyle(Int(minutes) == value ? Veil.background : .white)
                            .background(Int(minutes) == value ? Veil.accent : .white.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle()).pointerHighlight()
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Text(tr("cover.delay"))
                Spacer()
                TextField(tr("cover.delay"), text: $minutes)
                    .labelsHidden().multilineTextAlignment(.center)
                    .textFieldStyle(.plain).monospacedDigit().frame(width: 66, height: 30)
                    .insetControl(.black.opacity(0.2))
                Text(tr("rules.minutes"))
            }
            Text(tr(selection == nil ? "cover.range" : "cover.session"))
                .foregroundStyle(selection == nil ? Color.orange : Veil.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
