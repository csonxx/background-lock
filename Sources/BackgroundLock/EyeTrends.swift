import Charts
import SwiftUI

struct EyeTrends: View {
    let monitor: EyeMonitor
    @State private var days = 7
    @State private var unit = Calendar.Component.day
    @State private var metric = 0
    @State private var hovered: Date?

    private var start: Date {
        let today = monitor.engine.day.start
        let cal = Calendar.current
        if days == 0 { return min(today, monitor.history.first?.id ?? today) }
        if days == 365 { return cal.date(byAdding: .month, value: -12, to: today)! }
        return cal.date(byAdding: .day, value: 1 - days, to: today)!
    }

    private var domain: ClosedRange<Date> {
        let cal = Calendar.current
        let first = cal.dateInterval(of: unit, for: start)!.start
        let last = cal.dateInterval(of: unit, for: monitor.engine.day.start)!.end
        return first...last
    }

    private var series: [EyeSummary] {
        let today = monitor.engine.day
        let first = start
        var list = monitor.history.filter { $0.id < today.start && $0.id >= first }
        list.append(EyeSummary(today))
        return EyeSummary.groups(list, component: unit)
    }

    private var accent: Color {
        switch metric {
        case 1: Veil.gold
        case 2: Veil.mint
        default: Veil.accent
        }
    }

    var body: some View {
        let points = series
        let total = points.reduce(into: EyeSummary(start: monitor.engine.day.start)) { $0.add($1) }
        VStack(spacing: 0) {
            PanelHeading(title: "eye.trends") {
                Menu {
                    Picker(tr("history.range"), selection: $days) {
                        ForEach([7, 28, 90, 365, 0], id: \.self) { duration in
                            Text(rangeName(duration)).tag(duration)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label(rangeName(days), systemImage: "calendar")
                }.menuStyle(.borderlessButton).fixedSize().tint(Veil.text)
                    .padding(.horizontal, 10).frame(height: 32).insetControl()
                Button { monitor.export() } label: {
                    Label(tr("history.export"), systemImage: "square.and.arrow.up")
                }.buttonStyle(ActionStyle(primary: false, compact: true))
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    metricButton("history.usage", EyeTime.short(total.usage), "clock", 0)
                    if !monitor.rules.fixed {
                        metricButton("eye.peak", EyeTime.short(total.peak), "sun.max", 1)
                    }
                    metricButton("eye.rate", total.rate.map { "\($0)%" } ?? "—", "checkmark.circle", 2)
                }
                Divider().padding(.bottom, 18)
                HStack(spacing: 14) {
                    Text(tr(metric == 2 ? "history.rate" : "history.minutes"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Veil.dim)
                    if let point = points.first(where: { $0.id == hovered }) {
                        Text(detail(point)).foregroundStyle(accent).monospacedDigit().lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Segments(title: "history.unit", selection: $unit,
                             choices: [("history.days", .day), ("history.weeks", .weekOfYear), ("history.months", .month)])
                        .frame(width: 208)
                }.padding(.horizontal, 5)
                Group {
                    if monitor.loading { ProgressView() }
                    else if total.usage == 0 && total.popups == 0 {
                        placeholder(monitor.rules.enabled ? "focus.noRecord" : "history.empty")
                    } else if metric == 2 && total.popups == 0 {
                        placeholder("history.noPopups")
                    } else {
                        plot(points)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 6).padding(.vertical, 22)
                Divider()
                Label(tr("history.summary", total.completed, total.popups), systemImage: "info.circle")
                    .font(.system(size: 12)).foregroundStyle(Veil.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5).padding(.vertical, 17)
            }
            .padding(.horizontal, 19).eyeCard()
            .padding(.horizontal, 28).padding(.bottom, 24)
        }
        .onAppear { monitor.loadHistory() }
        .onChange(of: days) { hovered = nil }
        .onChange(of: unit) { hovered = nil }
    }

    private func rangeName(_ duration: Int) -> String {
        switch duration {
        case 7: tr("history.week")
        case 28: tr("history.month")
        case 90: tr("history.quarter")
        case 365: tr("history.year")
        default: tr("history.all")
        }
    }

    private func placeholder(_ key: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "chart.bar.xaxis").font(.system(size: 32, weight: .light))
                .foregroundStyle(Veil.accent)
            Text(tr(key)).font(.system(size: 14)).foregroundStyle(Veil.dim)
        }
    }

    private func detail(_ point: EyeSummary) -> String {
        let label = point.id.formatted(.dateTime.year().month().day().locale(Localization.shared.locale))
        let formatted = metric == 2 ? point.rate.map { "\($0)%" } ?? "—"
            : EyeTime.short(metric == 0 ? point.usage : point.peak)
        return label + "  ·  " + formatted
    }

    private func plot(_ points: [EyeSummary]) -> some View {
        let scale = domain
        let ticks = Calendar.current.dateComponents([unit], from: scale.lowerBound, to: scale.upperBound)
            .value(for: unit) ?? 7
        let width: MarkDimension = ticks < 7 ? .fixed(48) : .ratio(0.56)
        return Chart(points) { item in
            if let height = value(item) {
                BarMark(x: .value(tr("history.range"), item.id, unit: unit),
                        y: .value(tr("history.time"), height), width: width)
                    .foregroundStyle(LinearGradient(colors: [accent, accent.opacity(0.53)],
                                                     startPoint: .top, endPoint: .bottom))
                    .cornerRadius(6)
                    .opacity(hovered == nil || hovered == item.id ? 1 : 0.52)
            }
        }
        .chartXScale(domain: scale)
        .chartYScale(domain: 0...(metric == 2 ? 100 : max(1, (points.compactMap(value).max() ?? 0) * 1.1)))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundStyle(Veil.line)
                AxisValueLabel().foregroundStyle(Veil.dim)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: min(8, max(1, ticks)))) { mark in
                AxisValueLabel {
                    if let date = mark.as(Date.self), date < scale.upperBound {
                        Text(unit == .month ? date.formatted(.dateTime.year(.twoDigits).month(.twoDigits).locale(Localization.shared.locale)) :
                                date.formatted(.dateTime.month(.defaultDigits).day().locale(Localization.shared.locale)))
                            .foregroundStyle(Veil.dim)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { area in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let point) = phase, let frame = proxy.plotFrame,
                          area[frame].contains(point),
                          let date: Date = proxy.value(atX: point.x - area[frame].minX) else {
                        hovered = nil
                        return
                    }
                    let start = Calendar.current.dateInterval(of: unit, for: date)?.start
                    hovered = points.first(where: { $0.id == start })?.id
                }
            }
        }
    }

    private func value(_ point: EyeSummary) -> Double? {
        if metric == 2 { return point.rate.map(Double.init) }
        return Double(metric == 0 ? point.usage : point.peak) / 60
    }

    private func metricButton(_ name: String, _ value: String, _ symbol: String, _ index: Int) -> some View {
        let selected = metric == index
        return Button { metric = index } label: {
            VStack(alignment: .leading, spacing: 10) {
                Label(tr(name), systemImage: symbol)
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(selected ? accent : Veil.dim)
                Text(value).font(.system(size: 26, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.68)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 20)
            .overlay(alignment: .bottom) {
                Capsule().fill(selected ? accent : .clear).frame(height: 3)
            }
            .contentShape(Rectangle()).pointerHighlight(radius: 12)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
