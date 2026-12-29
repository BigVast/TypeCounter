import Foundation

struct DayStats: Codable {
    var date: String
    var chars: Int = 0            // 有效字数（中文汉字 / 英文非空白字符）
    var keystrokes: Int = 0       // 按键总数（keyDown）
    var backspaces: Int = 0
    var returns: Int = 0
    var hourly: [Int] = Array(repeating: 0, count: 24)
    var appChars: [String: Int] = [:]
    var updatedAt: Date = Date()

    mutating func add(chars n: Int, app: String) {
        guard n > 0 else { return }
        let cal = Calendar.current
        let h = cal.component(.hour, from: Date())
        if h >= 0 && h < 24 { hourly[h] += n }
        chars += n
        appChars[app, default: 0] += n
        updatedAt = Date()
    }
}

func dateKey(_ d: Date = Date()) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f.string(from: d)
}

/// 周一至周日聚合统计（按已有按天文件计算，不额外落盘）
struct WeekStats {
    var startKey: String = ""
    var endKey: String = ""
    var chars: Int = 0
    var keystrokes: Int = 0
    var backspaces: Int = 0
    var returns: Int = 0
    var daily: [Int] = Array(repeating: 0, count: 7)
    var appChars: [String: Int] = [:]
    var elapsedDays: Int = 1
    var activeDays: Int = 0
    var lastWeekSamePeriod: Int = 0

    var rangeLabel: String {
        guard !startKey.isEmpty else { return "" }
        return "\(String(startKey.suffix(5)))–\(String(endKey.suffix(5)))"
    }

    var dailyAvg: Int { elapsedDays > 0 ? chars / elapsedDays : 0 }
}

final class StatsStore {
    private let dir: URL
    private var current: DayStats
    private var lastPersist: Date = .distantPast
    private var sampleTimes: [Date] = []   // 最近 60s 的字数时间戳，用于实时速率

    init() {
        let base = ProcessInfo.processInfo.environment["TYPECOUNTER_DATA_DIR"].flatMap { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
               .appendingPathComponent("TypeCounter", isDirectory: true)
        self.dir = base
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = dateKey()
        self.current = Self.load(dir: dir, key: key) ?? DayStats(date: key)
    }

    private static func fileURL(dir: URL, key: String) -> URL {
        dir.appendingPathComponent("\(key).json")
    }

    private static func load(dir: URL, key: String) -> DayStats? {
        guard let data = try? Data(contentsOf: fileURL(dir: dir, key: key)) else { return nil }
        return try? JSONDecoder().decode(DayStats.self, from: data)
    }

    private func rolloverIfNeeded() {
        let key = dateKey()
        if current.date != key {
            persist()
            current = Self.load(dir: dir, key: key) ?? DayStats(date: key)
            sampleTimes.removeAll()
        }
    }

    var today: DayStats {
        rolloverIfNeeded()
        return current
    }

    func addChars(_ n: Int, app: String) {
        guard n > 0 else { return }
        rolloverIfNeeded()
        current.add(chars: n, app: app)
        let now = Date()
        for _ in 0..<n { sampleTimes.append(now) }
        persistIfNeeded(force: false)
    }

    func addKeystroke(backspace: Bool = false, ret: Bool = false) {
        rolloverIfNeeded()
        current.keystrokes += 1
        if backspace { current.backspaces += 1 }
        if ret { current.returns += 1 }
        persistIfNeeded(force: false)
    }

    func resetToday() {
        rolloverIfNeeded()
        current = DayStats(date: current.date)
        sampleTimes.removeAll()
        persist()
    }

    var charsPerMinute: Int {
        let cutoff = Date().addingTimeInterval(-60)
        while let first = sampleTimes.first, first < cutoff { sampleTimes.removeFirst() }
        return sampleTimes.count
    }

    private func persistIfNeeded(force: Bool) {
        if force || Date().timeIntervalSince(lastPersist) >= 2 {
            persist()
        }
    }

    func persist() {
        let snap = current
        let url = Self.fileURL(dir: dir, key: snap.date)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: url, options: .atomic)
        }
        lastPersist = Date()
    }

    func historyDays(limit: Int = 7) -> [DayStats] {
        var out: [DayStats] = []
        for i in 0..<limit {
            let d = Calendar.current.date(byAdding: .day, value: -i, to: Date())!
            let key = dateKey(d)
            if let s = (key == current.date ? current : Self.load(dir: dir, key: key)) {
                out.append(s)
            }
        }
        return out
    }

    /// weekOffset: 0 = 本周，-1 = 上周，以此类推；周一为一周第一天
    func weekStats(weekOffset: Int = 0) -> WeekStats {
        rolloverIfNeeded()
        let cal = Calendar.current
        let today = Date()
        let todayKey = dateKey(today)
        let weekday = cal.component(.weekday, from: today)  // 1=周日, 2=周一 ... 7=周六
        let daysFromMonday = weekday == 1 ? 6 : weekday - 2
        let monday = cal.date(byAdding: .day, value: -(daysFromMonday - 7 * weekOffset), to: today)!

        var result = WeekStats()
        result.startKey = dateKey(monday)
        result.endKey = dateKey(cal.date(byAdding: .day, value: 6, to: monday)!)
        var elapsed = 0

        for i in 0..<7 {
            let key = dateKey(cal.date(byAdding: .day, value: i, to: monday)!)
            if key > todayKey { continue }  // 未来日期不计入
            elapsed += 1
            let s = (key == current.date) ? current : Self.load(dir: dir, key: key)
            guard let s else { continue }
            result.daily[i] = s.chars
            result.chars += s.chars
            result.keystrokes += s.keystrokes
            result.backspaces += s.backspaces
            result.returns += s.returns
            for (app, count) in s.appChars { result.appChars[app, default: 0] += count }
            if s.chars > 0 { result.activeDays += 1 }
        }
        result.elapsedDays = max(1, elapsed)

        // 上周同期（上周一到与今天相同的星期位置），仅本周计算环比
        if weekOffset == 0 {
            let lastMonday = cal.date(byAdding: .day, value: -7, to: monday)!
            for i in 0...daysFromMonday {
                let key = dateKey(cal.date(byAdding: .day, value: i, to: lastMonday)!)
                if let s = Self.load(dir: dir, key: key) { result.lastWeekSamePeriod += s.chars }
            }
        }
        return result
    }
}

/// 计算 old -> new 之间插入的片段（公共前缀 + 公共后缀）
func insertedSegment(from old: String, to new: String) -> String {
    let a = Array(old), b = Array(new)
    var prefix = 0
    while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] { prefix += 1 }
    var suffix = 0
    while suffix < a.count - prefix && suffix < b.count - prefix
            && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
    guard b.count - prefix - suffix > 0 else { return "" }
    return String(b[prefix..<(b.count - suffix)])
}
