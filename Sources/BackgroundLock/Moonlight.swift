import SwiftUI

struct Artwork {
    let icon: NSImage?
    let portrait: NSImage?
    let landscape: NSImage?

    init(directory: URL? = Bundle.main.resourceURL) {
        func image(_ name: String) -> NSImage? {
            directory.flatMap { NSImage(contentsOf: $0.appendingPathComponent(name)) }
        }
        icon = image("AppIcon.icns") ?? image("Moonveil.png")
        portrait = image("Moonlight.png")
        landscape = image("MoonlightWide.png")
    }
}

/// Shared by the live preview and the non-activating curtain on each display.
struct MoonlightClock: View {
    let date: Date
    let artwork: Artwork
    let black: Bool
    var preview = false

    nonisolated static func digits(for date: Date, in calendar: Calendar = .current) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let image = size.width >= size.height ? artwork.landscape : artwork.portrait
            let fontSize = min(128, size.width * 0.223, size.height * 0.135)
            let drift = preview ? 0 : CGFloat(Int(date.timeIntervalSince1970 / 60) % 7 - 3) * 3
            ZStack {
                Color.black
                if !black, let image {
                    Image(nsImage: image)
                        .resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped().accessibilityHidden(true)
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.08), location: 0),
                        .init(color: .clear, location: 0.54),
                        .init(color: .black.opacity(0.64), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                VStack(spacing: 0) {
                    Text(date.formatted(.dateTime.month().day().weekday(.wide).locale(Localization.shared.locale)))
                        .font(.system(size: max(13, fontSize * 0.215), weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(Self.digits(for: date))
                        .font(.system(size: fontSize, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                .shadow(color: .black.opacity(0.23), radius: 8, y: 2)
                .position(x: size.width / 2, y: size.height * (black ? 0.43 : 0.225) + drift)
            }
        }
        .ignoresSafeArea()
    }
}
