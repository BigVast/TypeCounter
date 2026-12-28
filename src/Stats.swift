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
