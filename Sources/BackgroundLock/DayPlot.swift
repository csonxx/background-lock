import SwiftUI

struct HourBucket {
    let date: Date
    var use = 0
    var peak = 0
}

extension EyeDay {
    func hours(calendar: Calendar = .current) -> [HourBucket] {
        guard let end = calendar.dateInterval(of: .day, for: start)?.end else { return [] }
        let count = Int(ceil(end.timeIntervalSince(start) / 3600))
        var result = (0..<count).map { HourBucket(date: start.addingTimeInterval(Double($0 * 3600))) }
        for (minute, sample) in minutes {
            let offset = Double(minute) * 60 - start.timeIntervalSince1970
            guard offset >= 0 && offset < end.timeIntervalSince(start) else { continue }
            let index = Int(offset / 3600)
            result[index].use += sample.use
            result[index].peak += sample.peak
        }
        return result
    }
}

struct DayPlot: View {
    let day: EyeDay
    let hourly: Bool
    var fixed = false
    @State private var hover: Double?
    private let tint = Veil.accent
    private let amber = Veil.gold

    var body: some View {
        let hours = day.hours()
        let count = max(1, hours.count)
        VStack(spacing: 7) {
            GeometryReader { geometry in
                Canvas { context, size in
                    for level in 0...2 {
                        let y = size.height * Double(level) / 2
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(line, with: .color(.white.opacity(0.13)),
                                       style: StrokeStyle(lineWidth: 1, dash: level == 2 ? [] : [3, 4]))
                    }
                    let step = size.width / Double(count)
                    if hourly {
                        for (i, sample) in hours.enumerated() {
                            let x = (Double(i) + 0.18) * step
                            let height = max(2, size.height * Double(sample.use) / 3600)
                            let top = size.height - height
                            let bar = CGRect(x: x, y: top, width: step * 0.64, height: height)
                            let shade = GraphicsContext.Shading.linearGradient(
                                Gradient(colors: [tint, Veil.blue.opacity(0.65)]),
                                startPoint: CGPoint(x: x, y: top), endPoint: CGPoint(x: x, y: size.height))
                            context.fill(Path(roundedRect: bar, cornerRadius: 4),
                                         with: sample.use == 0 ? .color(.white.opacity(0.13)) : shade)
                            if !fixed && sample.peak > 0 {
                                let peak = CGRect(x: x, y: top, width: bar.width,
                                                  height: size.height * Double(sample.peak) / 3600)
                                context.fill(Path(roundedRect: peak, cornerRadius: 2), with: .color(amber))
                            }
                        }
                    } else {
                        var path = Path()
                        var previous = -2
                        for (key, sample) in day.minutes.sorted(by: { $0.key < $1.key }) {
                            guard sample.fixed != true else { continue }
                            let minute = Double(key) - day.start.timeIntervalSince1970 / 60
                            let point = CGPoint(x: size.width * minute / Double(count * 60),
                                                y: size.height * (1 - Double(sample.percentage) / 100))
                            if previous + 1 == key { path.addLine(to: point) } else { path.move(to: point) }
                            previous = key
                        }
                        context.stroke(path, with: .color(tint), lineWidth: 2)
                    }
                    if let hover {
                        let rect = CGRect(x: floor(hover * Double(count)) * step, y: 0,
                                          width: step, height: size.height)
                        context.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(tint.opacity(0.13)))
                    }
                }
                .overlay {
                    if day.minutes.isEmpty || (!hourly && day.minutes.values.allSatisfy { $0.fixed == true }) {
                        Text(tr("focus.noRecord")).foregroundStyle(Veil.dim)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        hover = min(0.99999, max(0, point.x / max(1, geometry.size.width)))
                    } else { hover = nil }
                }
            }
            HStack {
                ForEach(0..<5) { index in
                    let date = day.start.addingTimeInterval(Double(index * count) * 900)
                    Text(index == 4 ? "24" : String(format: "%02d", Calendar.current.component(.hour, from: date)))
                    if index < 4 { Spacer() }
                }
            }.monospacedDigit()
            if let hover, !hours.isEmpty {
                let bucket = hours[Int(hover * Double(count))]
                let time = MoonlightClock.digits(for: bucket.date)
                Text(fixed ? time + " · " + EyeTime.short(bucket.use)
                     : tr("focus.details", time, EyeTime.short(bucket.use), EyeTime.short(bucket.peak))).lineLimit(1)
            } else {
                HStack(spacing: 18) {
                    Label(hourly ? tr("focus.use") : tr("eye.fatigue"), systemImage: "circle.fill").imageScale(.small)
                        .foregroundStyle(tint)
                    if hourly && !fixed { Label(tr("eye.peak"), systemImage: "circle.fill").imageScale(.small).foregroundStyle(amber) }
                    Spacer()
                    Text(hourly ? tr("time.minutes", 60) : "100%")
                }
            }
        }.font(.system(size: 11.5)).foregroundStyle(Veil.dim)
    }
}
