import Foundation
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

struct FocusInfo {
    let appName: String
    let element: AXUIElement
    let text: String
}

private struct PendingAscii {
    let text: String
    let time: Date
    let baselineLen: Int
}

final class InputMonitor {
    let store: StatsStore
    fileprivate var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?
    private var debounceTimer: Timer?
    private var lastText: String = ""
    private var lastElement: AXUIElement?
    private var pendingAscii: [PendingAscii] = []
    private var lastAppName: String = "未知应用"

    var onPermissionChange: ((Bool) -> Void)?
    var onDataChange: (() -> Void)?
    private(set) var trusted: Bool = AXIsProcessTrusted()

    init(store: StatsStore) {
        self.store = store
        globalMonitor = self
    }

    var isRunning: Bool { eventTap != nil }

    func start() {
        startTap()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let t = AXIsProcessTrusted()
            if t != self.trusted {
                self.trusted = t
                self.onPermissionChange?(t)
            }
            if self.eventTap == nil && t { self.startTap() }
        }
    }

    private func startTap() {
        guard eventTap == nil, AXIsProcessTrusted() else { return }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: eventTapCallback, userInfo: nil) else {
            return
        }
        eventTap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        if !trusted { trusted = true; onPermissionChange?(true) }
    }

    func handleKeyEvent(_ event: CGEvent) {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if keyCode == 51 { store.addKeystroke(backspace: true) }
        else if keyCode == 36 || keyCode == 76 { store.addKeystroke(ret: true) }
        else if !isNonPrintableKey(keyCode) { store.addKeystroke() }

        // 120ms 防抖：等中文输入法完成拼音组合并提交汉字后再读取文本
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.debounceTimer?.invalidate()
            self.debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                self?.sampleFocusedText()
            }
        }
    }

    private func isNonPrintableKey(_ code: Int64) -> Bool {
        let nonPrintable: Set<Int64> = [53, 115, 116, 121, 122, 123, 124, 125, 126,
                                        96, 97, 98, 99, 100, 101, 102, 103, 105, 107, 113, 106, 109, 111, 110]
        return nonPrintable.contains(code)
    }

    private func focusedInfo() -> FocusInfo? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        var focused: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused)
        guard err == .success, let focused,
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let el = focused as! AXUIElement
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &val) == .success,
              let text = val as? String else { return nil }
        return FocusInfo(appName: app.localizedName ?? app.bundleIdentifier ?? "未知应用",
                         element: el, text: text)
    }

    private func sameElement(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool {
        guard let a, let b else { return false }
        return CFEqual(a, b)
    }

    private func isChineseIM() -> Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return false }
        guard let prop = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
        let id = Unmanaged<CFString>.fromOpaque(prop).takeUnretainedValue() as String
        return id.contains("SCIM") || id.contains("Pinyin") || id.contains("Wubi")
            || id.contains("TCIM") || id.contains("Chinese") || id.contains("com.apple.inputmethod.SC")
    }

    private func isCountable(_ ch: Character, chineseIM: Bool) -> Bool {
        if ch.isWhitespace || ch.isNewline { return false }
        for scalar in ch.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
            if chineseIM && ((scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)) {
                return false // 拼音字母中间态，不计
            }
        }
        return true
    }

    private func sampleFocusedText() {
        guard let info = focusedInfo() else { return }
        lastAppName = info.appName
        let chineseIM = isChineseIM()

        if !sameElement(lastElement, info.element) {
            flushPendingAscii(currentText: info.text, sameElement: false, app: info.appName)
            lastElement = info.element
            lastText = info.text
            onDataChange?()
            return
        }

        let inserted = insertedSegment(from: lastText, to: info.text)
        // 单次增量过大视为粘贴，不计入打字字数
        if inserted.count > 40 {
            lastText = info.text
            pendingAscii.removeAll()
            onDataChange?()
            return
        }
        if !inserted.isEmpty {
            var count = 0
            var asciiRun = ""
            for ch in inserted {
                if isCountable(ch, chineseIM: chineseIM) {
                    count += 1
                } else if chineseIM && !ch.isWhitespace {
                    // 中文输入法下临时输入的英文，暂存等待确认是否被拼音替换
                    asciiRun.append(ch)
                }
            }
            if !asciiRun.isEmpty {
                pendingAscii.append(PendingAscii(text: asciiRun, time: Date(), baselineLen: lastText.count))
            }
            if count > 0 {
                store.addChars(count, app: info.appName)
                onDataChange?()
            }
        }
        lastText = info.text
        flushPendingAscii(currentText: info.text, sameElement: true, app: info.appName)
    }

    private func flushPendingAscii(currentText: String, sameElement: Bool, app: String) {
        guard !pendingAscii.isEmpty else { return }
        let now = Date()
        var kept: [PendingAscii] = []
        var bonus = 0
        for p in pendingAscii {
            if !sameElement {
                continue // 切换输入框，丢弃未确认内容
            }
            if now.timeIntervalSince(p.time) >= 0.75
                && currentText.count >= p.baselineLen + p.text.count
                && currentText.contains(p.text) {
                bonus += p.text.count
            } else if now.timeIntervalSince(p.time) < 0.75 {
                kept.append(p)
            }
        }
        pendingAscii = kept
        if bonus > 0 {
            store.addChars(bonus, app: app)
            onDataChange?()
        }
    }
}

private var globalMonitor: InputMonitor?

private func eventTapCallback(proxy: CGEventTapProxy, type: CGEventType,
                              event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = globalMonitor?.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if type == .keyDown { globalMonitor?.handleKeyEvent(event) }
    return Unmanaged.passUnretained(event)
}
