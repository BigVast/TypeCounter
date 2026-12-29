import Foundation
import AppKit
import SwiftUI
import Combine

// MARK: - 主题色（深紫 + 浅色底）
private extension Color {
    static let tcPrimary = Color(red: 78/255, green: 15/255, blue: 156/255)
    static let tcSoft = Color(red: 241/255, green: 236/255, blue: 250/255)
    static let tcBorder = Color(red: 201/255, green: 184/255, blue: 232/255)
    static let tcHighlight = Color(red: 220/255, green: 209/255, blue: 242/255)
    static let tcPage = Color(red: 247/255, green: 247/255, blue: 245/255)
    static let tcLine = Color(red: 230/255, green: 228/255, blue: 221/255)
    static let tcText = Color(red: 31/255, green: 29/255, blue: 26/255)
    static let tcMuted = Color(red: 118/255, green: 114/255, blue: 122/255)
}

enum PanelTab: String {
    case today = "今日"
    case week = "本周"
}

final class DashboardModel: ObservableObject {
    @Published var stats: DayStats
    @Published var cpm: Int = 0
    @Published var trusted: Bool
    @Published var history: [DayStats] = []
    @Published var week: WeekStats = WeekStats()
    @Published var weekOffset: Int = 0
    @Published var tab: PanelTab = .today
    @Published var launchAtLogin: Bool
    let monitor: InputMonitor

    private static let agentPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.kyle.typecounter.plist")

    init(store: StatsStore, monitor: InputMonitor) {
        self.monitor = monitor
        self.stats = store.today
        self.trusted = monitor.trusted
        self.launchAtLogin = FileManager.default.fileExists(atPath: Self.agentPath.path)
        self.history = store.historyDays()
        self.week = store.weekStats()
        monitor.onDataChange = { [weak self] in self?.refresh() }
        monitor.onPermissionChange = { [weak self] t in
            self?.trusted = t
            self?.refresh()
        }
    }

    func refresh() {
        stats = monitor.store.today
        cpm = monitor.store.charsPerMinute
        history = monitor.store.historyDays(limit: 7)
        week = monitor.store.weekStats(weekOffset: weekOffset)
    }

    func shiftWeek(_ delta: Int) {
        let next = min(0, weekOffset + delta)
        guard next != weekOffset else { return }
        weekOffset = next
        refresh()
    }

    func requestAccess() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    func recheck() {
        let t = AXIsProcessTrusted()
        trusted = t
        if t { monitor.start() }
        refresh()
    }

    func resetToday() {
        let alert = NSAlert()
        alert.messageText = "重置今日统计？"
        alert.informativeText = "今天已记录的字数、按键数和应用分布将清零，历史日期不受影响。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "重置")
        alert.alertStyle = .warning
        if alert.runModal() == .alertSecondButtonReturn {
            monitor.store.resetToday()
            refresh()
        }
    }

    func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if launchAtLogin {
            _ = runLaunchctl("unload", "-w", Self.agentPath.path)
            try? fm.removeItem(at: Self.agentPath)
            launchAtLogin = false
        } else {
            let exe = Bundle.main.executablePath ?? ""
            let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>Label</key><string>com.kyle.typecounter</string>
            <key>ProgramArguments</key><array><string>\(exe)</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><true/>
            </dict></plist>
            """
            try? fm.createDirectory(at: Self.agentPath.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? xml.write(to: Self.agentPath, atomically: true, encoding: .utf8)
            _ = runLaunchctl("load", "-w", Self.agentPath.path)
            launchAtLogin = fm.fileExists(atPath: Self.agentPath.path)
        }
    }

    private func runLaunchctl(_ args: String...) -> Bool {
        let p = Process()
        p.launchPath = "/bin/launchctl"
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    func quit() { NSApp.terminate(nil) }
}

struct DashboardView: View {
    @ObservedObject var model: DashboardModel

    private var isWeek: Bool { model.tab == .week }
    private var mainChars: Int { isWeek ? model.week.chars : model.stats.chars }
    private var maxHour: Int { max(model.stats.hourly.max() ?? 1, 1) }
    private var topApps: [(String, Int)] {
        let source = isWeek ? model.week.appChars : model.stats.appChars
        return source.sorted { $0.value > $1.value }.prefix(5).map { ($0.key, $0.value) }
    }
    private var maxApp: Int { topApps.first?.1 ?? 1 }
    private var maxHistory: Int { max(model.history.map(\.chars).max() ?? 0, 1) }
    private var maxWeekDay: Int { max(model.week.daily.max() ?? 0, 1) }
    private var todayWeekIndex: Int? {
        guard model.weekOffset == 0 else { return nil }
        let wd = Calendar.current.component(.weekday, from: Date())
        return wd == 1 ? 6 : wd - 2
    }
    private var weekLabels: [String] { ["一", "二", "三", "四", "五", "六", "日"] }

    private var panelHeight: CGFloat {
        let available = (NSScreen.main?.visibleFrame.height ?? 900) - 120
        return min(560, max(400, available))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
            // 今日 / 本周 切换栏
            HStack(spacing: 5) {
                tabButton("今日", active: !isWeek) { model.tab = .today }
                tabButton("本周", active: isWeek) { model.tab = .week }
                Spacer()
                if isWeek {
                    navButton("‹", enabled: model.weekOffset < 0) { model.shiftWeek(-1) }
                    Text(model.week.rangeLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.tcMuted)
                    navButton("›", enabled: model.weekOffset < 0) { model.shiftWeek(1) }
                } else {
                    Text(model.stats.date)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.tcMuted)
                }
                Circle()
                    .fill(model.trusted ? Color(red: 0.18, green: 0.62, blue: 0.34) : Color(red: 0.85, green: 0.35, blue: 0.25))
                    .frame(width: 7, height: 7)
            }

            // 主数字
            HStack(alignment: .bottom, spacing: 6) {
                Text("\(mainChars)")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundColor(.tcPrimary)
                    .monospacedDigit()
                Text("字")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.tcPrimary)
                    .padding(.bottom, 5)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if isWeek {
                        Text("日均 \(model.week.dailyAvg) 字")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.tcPrimary)
                        Text("已记录 \(model.week.activeDays) 天")
                            .font(.system(size: 10.5))
                            .foregroundColor(.tcMuted)
                    } else {
                        Text("\(model.cpm) 字/分")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.tcPrimary)
                        Text("近 60 秒速率")
                            .font(.system(size: 10.5))
                            .foregroundColor(.tcMuted)
                    }
                }
                .padding(.bottom, 5)
            }
            .padding(.vertical, 2)

            // 三指标
            HStack(spacing: 8) {
                metric("按键", value: "\(isWeek ? model.week.keystrokes : model.stats.keystrokes)")
                metric("退格", value: "\(isWeek ? model.week.backspaces : model.stats.backspaces)")
                metric("回车", value: "\(isWeek ? model.week.returns : model.stats.returns)")
            }

            // 权限引导
            if !model.trusted {
                VStack(alignment: .leading, spacing: 7) {
                    Text("需要辅助功能权限")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.tcPrimary)
                    Text("系统设置 → 隐私与安全性 → 辅助功能，开启 TypeCounter 后点「重新检测」。")
                        .font(.system(size: 11.5))
                        .foregroundColor(.tcText)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("前往授权") { model.requestAccess() }
                            .buttonStyle(TertiaryButtonStyle(strong: true))
                        Button("重新检测") { model.recheck() }
                            .buttonStyle(TertiaryButtonStyle())
                        Spacer()
                    }
                }
                .padding(10)
                .background(Color.tcSoft)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.tcBorder, lineWidth: 1))
                .cornerRadius(8)
            }

            if isWeek {
                weekSection
                appRankingSection
            } else {
                hourSection
                appRankingSection
                historySection
            }

            Divider().background(Color.tcLine)

            // 底部
            HStack(spacing: 6) {
                Spacer()
                Button(model.launchAtLogin ? "自启 ✓" : "开机自启") { model.toggleLaunchAtLogin() }
                    .buttonStyle(TertiaryButtonStyle(strong: model.launchAtLogin))
                if !isWeek {
                    Button("重置") { model.resetToday() }
                        .buttonStyle(TertiaryButtonStyle())
                }
                Button("退出") { model.quit() }
                    .buttonStyle(TertiaryButtonStyle())
            }
            Text("口径：统计非空白字符，自动忽略拼音中间态与粘贴内容；周统计按周一至周日汇总。")
                .font(.system(size: 10))
                .foregroundColor(.tcMuted)
            }
            .padding(12)
            .frame(width: 352)
        }
        .frame(width: 352)
        .frame(maxHeight: panelHeight)
        .background(Color.tcPage)
    }

    private var hourSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("按小时分布")
            HStack(alignment: .bottom, spacing: 1) {
                ForEach(0..<24, id: \.self) { h in
                    let v = model.stats.hourly[h]
                    let ratio = CGFloat(v) / CGFloat(maxHour)
                    VStack(spacing: 2) {
                        Rectangle()
                            .fill(h == Calendar.current.component(.hour, from: Date()) ? Color.tcPrimary : Color.tcHighlight)
                            .frame(width: 10, height: max(2, ratio * 34))
                            .cornerRadius(2)
                        Text(h % 4 == 0 ? "\(h)" : "")
                            .font(.system(size: 8))
                            .foregroundColor(.tcMuted)
                            .lineLimit(1)
                            .frame(width: 12)
                    }
                    .frame(width: 12)
                }
            }
            .frame(height: 46)
        }
    }

    private var weekSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(model.weekOffset == 0 ? "本周每日" : "每日 · \(model.week.rangeLabel)")
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    let v = model.week.daily[i]
                    let isFuture = todayWeekIndex.map { i > $0 } ?? false
                    let isToday = todayWeekIndex == i
                    VStack(spacing: 2) {
                        Text(v > 0 ? "\(v)" : "")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.tcMuted)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(isFuture ? Color.tcLine : (isToday ? Color.tcPrimary : Color.tcHighlight))
                            .frame(width: 28, height: max(3, CGFloat(v) / CGFloat(maxWeekDay) * 24))
                        Text(weekLabels[i])
                            .font(.system(size: 9))
                            .foregroundColor(.tcMuted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 44)
            if model.weekOffset == 0 && model.week.lastWeekSamePeriod > 0 {
                let diff = model.week.chars - model.week.lastWeekSamePeriod
                let pct = diff * 100 / model.week.lastWeekSamePeriod
                HStack(spacing: 4) {
                    Text("上周同期 \(model.week.lastWeekSamePeriod) 字")
                    Text(diff >= 0 ? "+\(pct)%" : "\(pct)%")
                        .foregroundColor(diff >= 0 ? Color.tcPrimary : Color.tcMuted)
                }
                .font(.system(size: 10.5))
                .foregroundColor(.tcMuted)
            }
        }
    }

    private var appRankingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(isWeek ? "应用排行 · 本周" : "应用排行")
            if topApps.isEmpty {
                Text("暂无输入记录")
                    .font(.system(size: 12))
                    .foregroundColor(.tcMuted)
                    .padding(.vertical, 6)
            } else {
                ForEach(topApps, id: \.0) { name, count in
                    HStack(spacing: 8) {
                        Text(name)
                            .font(.system(size: 12))
                            .foregroundColor(.tcText)
                            .lineLimit(1)
                            .frame(width: 96, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3).fill(Color.tcHighlight)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.tcPrimary)
                                    .frame(width: max(4, g.size.width * CGFloat(count) / CGFloat(maxApp)))
                            }
                        }
                        .frame(height: 7)
                        Text("\(count)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.tcPrimary)
                            .frame(width: 38, alignment: .trailing)
                    }
                    .frame(height: 16)
                }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("近 7 天")
            let counts = Dictionary(uniqueKeysWithValues: model.history.map { ($0.date, $0.chars) })
            let days = (0..<7).map { i in
                dateKey(Calendar.current.date(byAdding: .day, value: -(6 - i), to: Date())!)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.self) { key in
                    let v = counts[key] ?? 0
                    VStack(spacing: 2) {
                        Text(v > 0 ? "\(v)" : "")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.tcMuted)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(key == model.stats.date ? Color.tcPrimary : Color.tcHighlight)
                            .frame(width: 28, height: max(3, CGFloat(v) / CGFloat(maxHistory) * 22))
                        Text(String(key.suffix(5)))
                            .font(.system(size: 8.5))
                            .foregroundColor(.tcMuted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 44)
        }
    }

    private func tabButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(active ? .white : .tcPrimary)
                .padding(.horizontal, 13)
                .padding(.vertical, 4)
                .background(active ? Color.tcPrimary : Color.tcSoft)
                .cornerRadius(6)
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func navButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.tcPrimary)
                .frame(width: 14, height: 18)
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(.tcMuted)
    }

    private func metric(_ label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundColor(.tcText)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(.tcMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(Color.white)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.tcLine, lineWidth: 1))
        .cornerRadius(7)
    }
}

struct TertiaryButtonStyle: ButtonStyle {
    var strong: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(strong ? .white : .tcPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(strong ? Color.tcPrimary : Color.tcSoft)
            .cornerRadius(6)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

final class MenuBarController: NSObject, NSPopoverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let model: DashboardModel
    private var timer: Timer?

    init(store: StatsStore, monitor: InputMonitor) {
        self.model = DashboardModel(store: store, monitor: monitor)
        super.init()
        if let button = statusItem.button {
            if let iconPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
               let icon = NSImage(contentsOfFile: iconPath) {
                icon.size = NSSize(width: 16, height: 16)
                button.image = icon
                button.imagePosition = .imageLeading
            }
            button.action = #selector(togglePopover)
            button.target = self
            button.toolTip = "TypeCounter · 今日打字统计"
        }
        popover.contentViewController = NSHostingController(rootView: DashboardView(model: model))
        popover.behavior = .transient
        popover.delegate = self
        refreshTitle()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshTitle()
        }
        let fromDMG = Bundle.main.bundlePath.hasPrefix("/Volumes/")
        if !monitor.trusted || fromDMG {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.showPermissionAlert(fromDMG: fromDMG)
            }
        }
    }

    private func showPermissionAlert(fromDMG: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if fromDMG {
            alert.messageText = "请先把 TypeCounter 拖到「应用程序」"
            alert.informativeText = "从 dmg 挂载目录直接运行，每次挂载路径都会变（TypeCounter / TypeCounter 1 / TypeCounter 2…），macOS 的辅助功能授权会随之失效。请退出当前程序，把 App 拖进 /Applications 后再打开并授权一次。"
            alert.addButton(withTitle: "打开应用程序文件夹")
        } else {
            alert.messageText = "TypeCounter 需要辅助功能权限"
            alert.informativeText = "用于统计全系统打字字数。请到「系统设置 → 隐私与安全性 → 辅助功能」勾选 TypeCounter，然后点面板里的「重新检测」。数据只保存在本机。"
            alert.addButton(withTitle: "前往授权")
        }
        alert.addButton(withTitle: "稍后")
        alert.alertStyle = .informational
        if alert.runModal() == .alertFirstButtonReturn {
            if fromDMG {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
            } else {
                model.requestAccess()
            }
        }
    }

    @objc private func togglePopover() {
        if popover.isShown { popover.performClose(nil) }
        else {
            model.refresh()
            if let button = statusItem.button {
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                popover.contentViewController?.view.window?.makeKey()
            }
        }
    }

    private func refreshTitle() {
        let s = model.stats
        let text = model.trusted ? "字 \(s.chars)" : "⚠ 需授权"
        if let button = statusItem.button, button.title != text {
            button.title = text
        }
    }

    func popoverDidClose(_ notification: Notification) {
        model.monitor.store.persist()
    }
}

// MARK: - 启动
let store = StatsStore()
let monitor = InputMonitor(store: store)
let controller = MenuBarController(store: store, monitor: monitor)
let appDelegate = AppDelegate()
monitor.start()
NSApp.setActivationPolicy(.accessory)
NSApp.delegate = appDelegate
NSApp.run()

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        store.persist()
    }
}
