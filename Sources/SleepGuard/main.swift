import AppKit
import CoreGraphics

enum Mode: Int {
    case idle = 0
    case human = 1
    case ai = 2

    var title: String {
        switch self {
        case .idle:  return "该休息一会儿了"
        case .human: return "能工智人使用中"
        case .ai:    return "人工智能使用中"
        }
    }

    var shortLabel: String {
        switch self {
        case .idle:  return "休息"
        case .human: return "智人"
        case .ai:    return "AI"
        }
    }

    var symbol: String {
        switch self {
        case .idle:  return "leaf"
        case .human: return "figure.walk"
        case .ai:    return "brain.head.profile"
        }
    }

    var caffeinateArgs: [String] {
        switch self {
        case .idle:  return []
        case .human: return ["-d", "-i", "-m", "-u"]
        case .ai:    return ["-i", "-m"]
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // 菜单栏
    private var statusItem: NSStatusItem!
    private var caffeinate: Process?
    private var mode: Mode = .idle

    // 睡眠守护（内置，不再依赖外部脚本和 launchd）
    private var armedAt: Date?
    private var lastAttempt: Date?
    private var attemptTimes: [Date] = []
    private var activeStreak = 0
    private var timer: Timer?
    private let watchQueue = DispatchQueue(label: "com.zhuyi.sleepguard.watch", qos: .utility)

    private let idleNeed: TimeInterval = 240     // 键鼠静止多久才补睡
    private let gap: TimeInterval = 300          // 两次尝试最小间隔
    private let maxPerHour = 6                   // 每小时最多补睡次数
    private let activeSec: TimeInterval = 60     // 活跃判定阈值
    private let activeChecks = 3                 // 连续几次活跃就自动解除

    private var logURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".sleepwatch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("log.tsv")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        applyMode(.idle)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopCaffeinate()
        disarm("quit", writeLog: false)
    }

    // MARK: - 点击

    @objc private func handleClick(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showModeMenu()
        } else {
            forceSleep()
        }
    }

    private func showModeMenu() {
        let menu = NSMenu()

        for m in [Mode.human, Mode.ai, Mode.idle] {
            let item = NSMenuItem(title: m.title, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.tag = m.rawValue
            item.target = self
            item.state = (m == mode) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let sleepItem = NSMenuItem(title: "主动睡眠（启动守护）", action: #selector(menuSleep), keyEquivalent: "")
        sleepItem.target = self
        menu.addItem(sleepItem)

        let statusTitle = armedAt == nil ? "守护：未启动" : "守护：运行中（\(Int(Date().timeIntervalSince(armedAt!))) 秒）"
        let statusItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        self.statusItem.menu = menu
        self.statusItem.button?.performClick(nil)
        self.statusItem.menu = nil
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let m = Mode(rawValue: sender.tag) else { return }
        applyMode(m)
    }

    @objc private func menuSleep() {
        forceSleep()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - 模式

    private func applyMode(_ m: Mode) {
        stopCaffeinate()
        mode = m
        if m != .idle {
            disarm("mode-\(m.shortLabel)")
        }
        if !m.caffeinateArgs.isEmpty {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
            p.arguments = m.caffeinateArgs + ["-w", String(getpid())]
            do {
                try p.run()
                caffeinate = p
            } catch {
                NSSound.beep()
            }
        }
        refreshStatusItem()
    }

    private func stopCaffeinate() {
        caffeinate?.terminate()
        caffeinate = nil
    }

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let img = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: mode.title)?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = true
        button.image = img
        button.imagePosition = .imageLeading
        button.title = " " + mode.shortLabel
        let armedText = armedAt == nil ? "守护未启动" : "守护运行中"
        button.toolTip = "当前：\(mode.title)\n\(armedText)\n左键：主动睡眠并启动守护；右键：切换模式"
    }

    // MARK: - 主动睡眠

    private func forceSleep() {
        applyMode(.idle)
        arm()
        watchQueue.asyncAfter(deadline: .now() + 1.2) {
            self.runProcess("/usr/bin/pmset", ["sleepnow"])
        }
    }

    // MARK: - 守护

    private func arm() {
        armedAt = Date()
        lastAttempt = nil
        attemptTimes = []
        activeStreak = 0
        appendLog("arm")
        startTimer()
        refreshStatusItem()
    }

    private func disarm(_ reason: String, writeLog: Bool = true) {
        guard armedAt != nil else { return }
        armedAt = nil
        lastAttempt = nil
        attemptTimes = []
        activeStreak = 0
        timer?.invalidate()
        timer = nil
        if writeLog { appendLog("disarm\t\(reason)") }
        refreshStatusItem()
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 120, repeats: true) { [weak self] _ in
            self?.tick()
        }
        t.tolerance = 30   // 允许系统推迟，省电
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard armedAt != nil else { return }

        watchQueue.async {
            let idle = Self.hidIdleSeconds()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.armedAt != nil else { return }
                self.handle(idle: idle)
            }
        }
    }

    private func handle(idle: TimeInterval) {
        // 连续多次看到有人操作 → 你回来了，自动解除
        if idle < activeSec {
            activeStreak += 1
            if activeStreak >= activeChecks {
                disarm("activity")
            }
            return
        }
        activeStreak = 0

        guard idle >= idleNeed else { return }

        // 屏幕还亮着 → 视为有人在看（追剧、读文档都不碰键鼠），绝不动手
        guard CGDisplayIsAsleep(CGMainDisplayID()) != 0 else { return }
        if let last = lastAttempt, Date().timeIntervalSince(last) < gap { return }

        attemptTimes = attemptTimes.filter { Date().timeIntervalSince($0) < 3600 }
        guard attemptTimes.count < maxPerHour else { return }

        let now = Date()
        lastAttempt = now
        attemptTimes.append(now)
        appendLog("sleep\tidle=\(Int(idle))s")
        runProcess("/usr/bin/pmset", ["sleepnow"])
    }

    // MARK: - 工具

    private func runProcess(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }

    /// 读取键鼠空闲秒数；先按类过滤（几十毫秒），失败再回退到全量导出
    private static func hidIdleSeconds() -> TimeInterval {
        if let ns = idleNanoseconds(classFiltered: true) {
            return TimeInterval(ns) / 1_000_000_000
        }
        if let ns = idleNanoseconds(classFiltered: false) {
            return TimeInterval(ns) / 1_000_000_000
        }
        return 0
    }

    private static func idleNanoseconds(classFiltered: Bool) -> UInt64? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        p.arguments = classFiltered ? ["-r", "-l", "-c", "IOHIDSystem"] : ["-l"]
        let pipe = Pipe()
        p.standardOutput = pipe
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") where line.contains("HIDIdleTime") {
            let parts = line.split(separator: "=")
            guard parts.count >= 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if let ns = UInt64(value) { return ns }
        }
        return nil
    }

    private func appendLog(_ line: String) {
        let stamp = Int(Date().timeIntervalSince1970)
        let text = "\(stamp)\t\(line)\n"
        if let data = text.data(using: .utf8) {
            if let handle = try? FileHandle(forWritingTo: logURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: logURL)
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
