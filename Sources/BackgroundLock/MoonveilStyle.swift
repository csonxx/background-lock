import SwiftUI

enum Veil {
    static let background = Color(red: 0.061, green: 0.076, blue: 0.119)
    static let surface = Color(red: 0.106, green: 0.129, blue: 0.186)
    static let sidebar = Color(red: 0.086, green: 0.103, blue: 0.16)
    static let text = Color(red: 0.952, green: 0.965, blue: 1)
    static let dim = Color(red: 0.677, green: 0.721, blue: 0.806)
    static let accent = Color(red: 0.64, green: 0.80, blue: 1)
    static let blue = Color(red: 0.41, green: 0.63, blue: 0.97)
    static let lilac = Color(red: 0.76, green: 0.70, blue: 1)
    static let mint = Color(red: 0.5, green: 0.88, blue: 0.79)
    static let gold = Color(red: 1, green: 0.784, blue: 0.53)
    static let line = Color.white.opacity(0.085)

    static var canvas: LinearGradient {
        LinearGradient(colors: [Color(red: 0.086, green: 0.109, blue: 0.172), background],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension View {
    func eyeCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return background(Veil.surface, in: shape)
            .overlay(shape.strokeBorder(Veil.line, lineWidth: 1).allowsHitTesting(false))
    }

    func insetControl(_ color: Color = .white.opacity(0.065), radius: CGFloat = 8) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(color, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.07)).allowsHitTesting(false))
            .contentShape(shape)
    }

    func pointerHighlight(radius: CGFloat = 9) -> some View {
        modifier(PointerHighlight(radius: radius))
    }
}

private struct PointerHighlight: ViewModifier {
    let radius: CGFloat
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background(.white.opacity(hovered && enabled ? 0.065 : 0),
                           in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered)
    }
}

struct PanelHeading<Controls: View>: View {
    let title: String
    @ViewBuilder var controls: () -> Controls

    var body: some View {
        HStack(spacing: 14) {
            Text(tr(title)).font(.system(size: 25, weight: .semibold)).tracking(-0.35)
                .lineLimit(1).layoutPriority(1)
            Spacer(minLength: 8)
            controls()
        }
        .frame(height: 82).padding(.horizontal, 28)
    }
}

struct SymbolTile: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(0.115), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct ActionStyle: ButtonStyle {
    let primary: Bool
    var compact = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let colors = primary
            ? [Color(red: 0.81, green: 0.89, blue: 1), Veil.accent]
            : [Color.white.opacity(0.12), Color.white.opacity(0.07)]
        let radius: CGFloat = compact ? 9 : 13
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .font(.system(size: compact ? 13 : 15, weight: primary ? .semibold : .medium))
            .lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(primary ? Veil.background : Veil.text)
            .padding(.horizontal, compact ? 13 : 12)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 32 : 46)
            .background(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(primary ? 0.25 : 0.13)).allowsHitTesting(false))
            .contentShape(shape).pointerHighlight(radius: radius)
            .brightness(configuration.isPressed ? -0.12 : 0)
            .opacity(enabled ? 1 : 0.42)
    }
}

/// Keep buttons individually focusable and labelled in the translated interface.
struct Segments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(String, Value)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices.indices, id: \.self) { index in
                let (label, value) = choices[index]
                let selected = selection == value
                Button { selection = value } label: {
                    Text(tr(label))
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.78)
                        .foregroundStyle(selected ? Veil.text : Veil.dim)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(selected ? Color.white.opacity(0.135) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle()).pointerHighlight(radius: 7)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3).insetControl(.black.opacity(0.24), radius: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr(title))
    }
}
