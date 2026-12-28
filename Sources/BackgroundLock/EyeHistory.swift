import Foundation

struct EyeSummary: Identifiable {
    let id: Date
    var usage = 0
    var peak = 0
    var popups = 0
    var completed = 0
    var reminders = 0

    init(_ day: EyeDay) {
        id = day.start
        usage = day.usage
        peak = day.peak
        popups = day.countedBreaks
        completed = day.completed
        reminders = day.reminders
    }

    init(start: Date) { id = start }

    var rate: Int? {
        popups > 0 ? Int((Double(completed) / Double(popups) * 100).rounded()) : nil
    }

    mutating func add(_ other: EyeSummary) {
        usage += other.usage
        peak += other.peak
        popups += other.popups
        completed += other.completed
        reminders += other.reminders
    }

    static func groups(_ days: [EyeSummary], component: Calendar.Component, calendar: Calendar = .current) -> [EyeSummary] {
        var values = [Date: EyeSummary]()
        for day in days {
            guard let start = calendar.dateInterval(of: component, for: day.id)?.start else { continue }
            values[start, default: EyeSummary(start: start)].add(day)
        }
        return values.values.sorted { $0.id < $1.id }
    }
}

/// Per-day files bound writes to at most one day's minute buckets. Longer history
/// is read only when the user opens trends or requests an export.
struct EyeHistory {
    let directory: URL

    static var local: EyeHistory {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return EyeHistory(directory: root.appendingPathComponent("local.backgroundlock/Eye", isDirectory: true))
    }

    private func file(for date: Date) -> URL {
        directory.appendingPathComponent("\(Int(date.timeIntervalSince1970)).json")
    }

    func save(_ day: EyeDay) throws {
        try validate(day, start: day.start)
        // The per-day file is a cumulative snapshot. Do not silently replace a
        // more complete file after a clock change, failed load or stale restart.
        if let old = try self.day(start: day.start) {
            guard old.usage <= day.usage, old.peak <= day.peak,
                  old.reminders <= day.reminders, old.popups <= day.popups,
                  old.completed <= day.completed, old.skipped <= day.skipped,
                  (old.deferred ?? 0) <= (day.deferred ?? 0),
                  old.alertedHours.isSubset(of: day.alertedHours),
                  old.minutes.allSatisfy({ key, prior in
                      guard let sample = day.minutes[key] else { return false }
                      return sample.use >= prior.use && sample.peak >= prior.peak
                  }) else { throw CocoaError(.fileWriteFileExists) }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(day).write(to: file(for: day.start), options: .atomic)
    }

    func day(start: Date) throws -> EyeDay? {
        let url = file(for: start)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let value = try JSONDecoder().decode(EyeDay.self, from: Data(contentsOf: url))
        try validate(value, start: start)
        return value
    }

    private func validate(_ value: EyeDay, start: Date) throws {
        guard value.start == start, (0...172800).contains(value.usage),
              (0...value.usage).contains(value.peak), (0...1_000_000).contains(value.reminders),
              (0...value.reminders).contains(value.popups),
              (0...value.popups).contains(value.completed), (0...value.popups).contains(value.skipped),
              (0...value.popups).contains(value.deferred ?? 0),
              value.completed + value.skipped <= value.countedBreaks,
              value.minutes.allSatisfy({ key, sample in
                  (0..<172800).contains(Double(key) * 60 - start.timeIntervalSince1970) &&
                      (0...60).contains(sample.use) && (0...sample.use).contains(sample.peak) &&
                      (0...100).contains(sample.percentage)
              }) else { throw CocoaError(.fileReadCorruptFile) }
    }

    private func dates() throws -> [Date] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> Int? in
                let name = url.deletingPathExtension().lastPathComponent
                guard let value = Int(name), String(value) == name,
                      (0...253_402_300_799).contains(value) else { return nil }
                return value
            }
            .map { Date(timeIntervalSince1970: TimeInterval($0)) }.sorted()
    }

    func summaries(onUnreadable: ((Date) -> Void)? = nil) throws -> [EyeSummary] {
        try dates().compactMap { date in
            do { return try day(start: date).map(EyeSummary.init) }
            catch {
                guard let onUnreadable else { throw error }
                onUnreadable(date)
                return nil
            }
        }
    }

    func export(to target: URL) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd,HH:mm,XXXXX"
        var csv = "date,time,time_zone,fatigue_percent,in_use,active_seconds,peak_seconds\n"
        for date in try dates() {
            guard let day = try day(start: date) else { continue }
            for (key, minute) in day.minutes.sorted(by: { $0.key < $1.key }) {
                let time = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(key * 60)))
                let fatigue = minute.fixed == true ? "" : String(minute.percentage)
                csv += "\(time),\(fatigue),\(minute.use > 0 ? 1 : 0),\(minute.use),\(minute.peak)\n"
            }
        }
        try Data(csv.utf8).write(to: target, options: .atomic)
    }
}

enum EyeTime {
    @MainActor static func short(_ seconds: Int) -> String {
        if seconds < 60 { return tr("time.seconds", seconds) }
        if seconds < 3600 { return tr("time.minutes", seconds / 60) }
        return tr("time.hours", seconds / 3600, seconds % 3600 / 60)
    }

    static func countdown(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
