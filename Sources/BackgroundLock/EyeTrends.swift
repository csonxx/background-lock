import Charts
import SwiftUI

struct EyeTrends: View {
    let monitor: EyeMonitor
    @State private var days = 7
    @State private var unit = Calendar.Component.day
    @State private var metric = 0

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

    var body: some View {
        let points = series
        let total = points.reduce(into: EyeSummary(start: monitor.engine.day.start)) { $0.add($1) }
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(tr("eye.trends")).font(.system(size: 22, weight: .semibold))
                Spacer()
                Picker(tr("history.range"), selection: $days) {
                    Text(tr("history.week")).tag(7)
                    Text(tr("history.month")).tag(28)
                    Text(tr("history.quarter")).tag(90)
                    Text(tr("history.year")).tag(365)
                    Text(tr("history.all")).tag(0)
                }.labelsHidden().frame(width: 140)
                Picker(tr("history.unit"), selection: $unit) {
                    Text(tr("history.days")).tag(Calendar.Component.day)
                    Text(tr("history.weeks")).tag(Calendar.Component.weekOfYear)
                    Text(tr("history.months")).tag(Calendar.Component.month)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 176)
                Button(tr("history.export")) { monitor.export() }
            }
            HStack(spacing: 12) {
                metricButton(tr("history.usage"), EyeTime.short(total.usage), 0)
                metricButton(tr("eye.peak"), EyeTime.short(total.peak), 1)
                metricButton(tr("eye.rate"), total.rate.map { "\($0)%" } ?? "—", 2)
            }
            Group {
                if monitor.loading { ProgressView() }
                else if total.usage == 0 && total.popups == 0 {
                    Label(tr("history.empty"), systemImage: "chart.bar.xaxis")
                        .foregroundStyle(.secondary)
                } else if metric == 2 && total.popups == 0 {
                    Text(tr("history.noPopups")).foregroundStyle(.secondary)
                } else {
                    Chart(points) { item in
                        if let height = value(item) {
                            BarMark(x: .value(tr("history.range"), item.id, unit: unit), y: .value(tr("history.time"), height))
                                .foregroundStyle(Veil.accent.gradient).cornerRadius(4)
                        }
                    }
                    .chartXScale(domain: domain)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 7)) { mark in
                            AxisGridLine()
                            AxisValueLabel {
                                if let date = mark.as(Date.self) {
                                    Text(unit == .month ? date.formatted(.dateTime.year(.twoDigits).month(.twoDigits).locale(Localization.shared.locale)) :
                                            date.formatted(.dateTime.month(.defaultDigits).day().locale(Localization.shared.locale)))
                                }
                            }
                        }
                    }
                    .chartYAxisLabel(metric == 2 ? tr("history.rate") : tr("history.minutes"))
                    .padding(16)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).eyeCard()
            Text(tr("history.summary", total.completed, total.popups))
                .foregroundStyle(.secondary).font(.system(size: 12))
        }
        .padding(.horizontal, 26).padding(.bottom, 24)
        .onAppear { monitor.loadHistory() }
    }

    private func value(_ point: EyeSummary) -> Double? {
        if metric == 2 { return point.rate.map(Double.init) }
        return Double(metric == 0 ? point.usage : point.peak) / 60
    }

    private func metricButton(_ name: String, _ value: String, _ index: Int) -> some View {
        Button { metric = index } label: {
            VStack(alignment: .leading, spacing: 7) {
                Text(name).font(.system(size: 13)).foregroundStyle(metric == index ? Color.mint : .secondary)
                Text(value).font(.system(size: 20, weight: .medium, design: .rounded))
            }.frame(maxWidth: .infinity, alignment: .leading).padding(15).eyeCard()
                .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.mint.opacity(metric == index ? 0.8 : 0)))
        }.buttonStyle(.plain)
    }
}
