import AppKit
import CoreGraphics
import CoreText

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
    private var awakeAccum: TimeInterval = 0
    private var presenceStreak = 0
    private var lastTickAt: Date?
    private var timer: Timer?

    // 倒计时
    private var countdownPanel: NSPanel?
    private var countdownTimer: Timer?
    private var countdownNumber: NSTextField?
    private var countdownCard: CountdownCardView?
    private var countdownStartedAt: Date?
    private var countdownShown = 5
    private var countdownTotal: TimeInterval { 5 }
    private let watchQueue = DispatchQueue(label: "com.zhuyi.sleepguard.watch", qos: .utility)

    private let idleNeed: TimeInterval = 240     // 键鼠静止多久才补睡
    private let gap: TimeInterval = 300          // 两次尝试最小间隔
    private let maxPerHour = 6                   // 每小时最多补睡次数
    private let presenceTTL: TimeInterval = 1800 // 有人在场的亮屏时间累计 30 分钟，解除守护
    private let presentSec: TimeInterval = 300   // 5 分钟内有输入，才算「人在」
    private let presenceChecks = 2               // 连续几次算在场，滤掉误触唤醒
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
        installSignalTrigger()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopCaffeinate()
        disarm("quit", writeLog: false)
    }

    // MARK: - 外部触发

    /// `kill -USR1 <pid>` 等价于点一下菜单栏左键（5 秒倒计时 → 睡眠）。
    /// 注意：SIGUSR1 的默认动作是「终止进程」，不注册处理器的话这条命令会把守护直接杀掉，
    /// 既不会倒计时也不会睡眠，而且 launchd 是 RunAtLoad 不会自动拉起 —— 2026-12-25 晚上就这么翻车的。
    private var signalSource: DispatchSourceSignal?

    private func installSignalTrigger() {
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [weak self] in
            self?.forceSleep()
        }
        src.resume()
        signalSource = src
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
        // 不要叫 statusItem：会遮蔽成员 self.statusItem（NSStatusItem），同函数里混用极易点错
        let statusLine = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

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
        if m == .ai {
            // AI 跑任务时不需要看屏幕，切到该模式立刻熄屏（不等到 10 分钟自动熄灭）
            runProcess("/usr/bin/pmset", ["displaysleepnow"])
        }
        refreshStatusItem()
    }

    private func stopCaffeinate() {
        caffeinate?.terminate()
        caffeinate = nil
    }

    private func refreshStatusItem() {
        guard let item = statusItem, let button = item.button else { return }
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
        if countdownPanel != nil {
            cancelCountdown()
            return
        }
        applyMode(.idle)
        startCountdown()
    }

    private func startCountdown() {
        countdownShown = Int(countdownTotal)
        countdownStartedAt = Date()

        // 尺寸只在 CountdownCardView 里定义一份，这里取引用，避免两处各写一遍后改一处就错位
        let cardW = CountdownCardView.cardW
        let cardH = CountdownCardView.cardH
        let pad = CountdownCardView.pad          // 四周留白，专门给自绘的多层阴影
        let W = cardW + pad * 2
        let H = cardH + pad * 2

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: W, height: H),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false                  // 阴影按规范自己画，不用系统那层单影
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let theme = CountdownTheme.resolve()

        let card = CountdownCardView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        card.autoresizingMask = [.width, .height]
        card.progress = 1
        card.theme = theme

        // 顶部：月亮图标 + 「睡眠守护」
        let icon = NSImageView(frame: NSRect(x: 0, y: 0, width: 13, height: 13))
        icon.image = NSImage(systemSymbolName: "moon.zzz.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
        icon.contentTintColor = theme.brand   // 与文字同色，图标退成前缀，不抢左半边重心
        icon.imageScaling = .scaleProportionallyUpOrDown

        let brandAttr = NSAttributedString(string: "睡眠守护", attributes: [
            .font: uiFont(12.5, "MiSans-Semibold"),
            .foregroundColor: theme.brand
        ])
        let brand = NSTextField(labelWithAttributedString: brandAttr)

        // 用字形墨迹边界算宽度：layout 宽度含左右侧边距，按它居中整组会视觉偏右
        let ink = CTLineGetBoundsWithOptions(
            CTLineCreateWithAttributedString(brandAttr as CFAttributedString),
            .useGlyphPathBounds)
        let iconW: CGFloat = 13
        let gap: CGFloat = 5
        // 居中基准取「字」而不是「图标 + 字」：人眼判断这行正不正，看的是中文四字标题本身。
        // 若把图标宽度也算进去整组居中，字永远被推到中线右侧 (iconW+gap)/2 ≈ 9pt，一眼就看出斜。
        let textInkLeft = pad + (cardW - ink.width) / 2 - 2
        // ↑ 末位 -2pt 是实测补偿：NSTextField 的实际绘制比 CTLine 墨迹稳定右偏约 3pt，
        //   补 2pt 后墨迹中心落在 519.5，和环、数字同轴（补 3pt 会过冲到 517.5）。
        icon.frame = NSRect(x: textInkLeft - gap - iconW, y: pad + 257, width: iconW, height: 13)
        let brandLayoutW = brandAttr.size().width
        brand.frame = NSRect(x: textInkLeft - ink.origin.x, y: pad + 253.5,
                            width: brandLayoutW + 6, height: 18)
        card.addSubview(icon)
        card.addSubview(brand)

        // 中间大数字（等宽数字，倒数时不抖动）
        let number = NSTextField(labelWithString: "\(countdownShown)")
        number.font = uiFont(46, "MiSans-Bold", monoDigits: true)
        number.textColor = theme.number
        number.alignment = .center
        number.frame = NSRect(x: 0, y: pad + 147, width: W, height: 66)
        card.addSubview(number)
        countdownNumber = number

        // 主说明
        let caption = NSTextField(labelWithString: "秒后进入睡眠")
        caption.font = uiFont(17, "MiSans-Semibold")
        caption.textColor = theme.caption
        caption.alignment = .center
        caption.frame = NSRect(x: 0, y: pad + 80, width: W, height: 24)
        card.addSubview(caption)

        // 小字提示
        let hint = NSTextField(labelWithString: "点「取消」，或再点一次菜单栏图标")
        hint.font = uiFont(11.5, "MiSans-Regular")
        hint.textColor = theme.hint
        hint.alignment = .center
        hint.frame = NSRect(x: 0, y: pad + 58, width: W, height: 16)
        card.addSubview(hint)

        // 取消按钮
        let cancel = CapsuleButton(title: "取消", target: self, action: #selector(cancelCountdown))
        cancel.isBordered = false
        cancel.theme = theme
        cancel.frame = NSRect(x: (W - 104) / 2, y: pad + 20, width: 104, height: 32)
        card.addSubview(cancel)

        panel.contentView = card
        // 出现在鼠标所在屏。NSScreen.main 是「正在接收键盘焦点」的屏，多屏时可能是另一块；
        // 点菜单栏时鼠标就在菜单栏那块屏上，按鼠标位置选屏才符合「我点的哪块就弹哪块」。
        let mouse = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let screen = targetScreen {
            let vf = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: vf.midX - W / 2, y: vf.midY - H / 2))
        } else {
            panel.center()
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        countdownPanel = panel
        countdownCard = card

        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            self?.countdownStep()
        }
        RunLoop.main.add(t, forMode: .common)
        countdownTimer = t
    }

    private func countdownStep() {
        guard let started = countdownStartedAt else { return }
        let remain = max(0, countdownTotal - Date().timeIntervalSince(started))
        countdownCard?.progress = CGFloat(remain / countdownTotal)

        let shown = Int(ceil(remain))
        if shown != countdownShown {
            countdownShown = shown
            countdownNumber?.stringValue = "\(shown)"
        }

        if remain <= 0 {
            finishCountdown()
        }
    }

    @objc private func cancelCountdown() {
        cancelCountdownPanel()
        refreshStatusItem()
    }

    private func cancelCountdownPanel() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownPanel?.close()
        countdownPanel = nil
        countdownNumber = nil
        countdownCard = nil
        countdownStartedAt = nil
    }

    private func finishCountdown() {
        cancelCountdownPanel()
        arm()
        watchQueue.asyncAfter(deadline: .now() + 0.3) {
            self.runProcess("/usr/bin/pmset", ["sleepnow"])
        }
    }

    // MARK: - 守护

    private func arm() {
        armedAt = Date()
        lastAttempt = nil
        attemptTimes = []
        activeStreak = 0
        awakeAccum = 0
        presenceStreak = 0
        lastTickAt = nil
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
        awakeAccum = 0
        presenceStreak = 0
        lastTickAt = nil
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

        // 按实际经过时间累加，不写死 tick 间隔：以后改 120 秒这个数，这里不用跟着改
        let now = Date()
        let elapsed = lastTickAt.map { now.timeIntervalSince($0) } ?? 120
        lastTickAt = now

        // 进程内直接读键鼠空闲，不再起 ioreg 子进程
        let idle = Self.idleSeconds()

        // 有人在操作 → 连续计数，攒够就解除（屏幕亮不亮都判断）
        if idle < activeSec {
            activeStreak += 1
            if activeStreak >= activeChecks {
                disarm("activity")
                return
            }
        } else {
            activeStreak = 0
        }

        // 屏幕亮着 → 不补睡；只累计「确实有人在」的亮屏时间，攒够 30 分钟解除
        if CGDisplayIsAsleep(CGMainDisplayID()) == 0 {
            if idle < presentSec { presenceStreak += 1 } else { presenceStreak = 0 }
            if presenceStreak >= presenceChecks { awakeAccum += elapsed }
            if awakeAccum >= presenceTTL {
                disarm("display-on")
                return
            }
            return
        }
        presenceStreak = 0

        guard idle >= idleNeed else { return }
        if let last = lastAttempt, Date().timeIntervalSince(last) < gap { return }

        attemptTimes = attemptTimes.filter { Date().timeIntervalSince($0) < 3600 }
        guard attemptTimes.count < maxPerHour else { return }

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
        do {
            try p.run()
        } catch {
            // 静默失败会让「守护运行中」变成谎话：pmset 调不动却查不到任何痕迹。
            // 统一回主线程写，保证 appendLog 串行（tick / finishCountdown 可能不同队列）。
            let msg = "exec-fail\t\(path) \(args.joined(separator: " "))\t\(error.localizedDescription)"
            DispatchQueue.main.async { [weak self] in self?.appendLog(msg) }
        }
    }

    /// 进程内读取键鼠空闲秒数（CoreGraphics，无子进程、无额外权限）
    private static func idleSeconds() -> TimeInterval {
        let anyInput = CGEventType(rawValue: ~0)!
        let t = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
        return max(0, t)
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

// MARK: - 倒计时视觉组件

/// MiSans 是这套 VI 的中文字体；万一没装就退回系统字体
func uiFont(_ size: CGFloat, _ name: String, monoDigits: Bool = false) -> NSFont {
    let fallbackWeight: NSFont.Weight = (name.contains("Heavy") || name.contains("Bold")) ? .bold : .medium
    let font = NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size, weight: fallbackWeight)
    guard monoDigits else { return font }
    let desc = font.fontDescriptor.addingAttributes([
        .featureSettings: [[
            NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
            NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector
        ]]
    ])
    return NSFont(descriptor: desc, size: size) ?? font
}

/// 一层阴影：Offset 用 AppKit 坐标（y 为负＝向下）
struct CountdownShadow {
    let offset: CGSize
    let blur: CGFloat
    let color: NSColor
}

/// 两套配色，按「锤科官网」规范取值（暖白 / 深灰 + 灰阶 + 多层薄影）
struct CountdownTheme {
    let cardTop: NSColor
    let cardBottom: NSColor
    let border: NSColor
    let topHighlight: NSColor
    let bottomShade: NSColor
    let stripe: NSColor?          // 竖条暗纹，只有白底用
    let ringTrack: NSColor
    let ringColor: NSColor
    let number: NSColor
    let caption: NSColor
    let hint: NSColor
    let brand: NSColor
    let buttonFill: NSColor
    let buttonFillPressed: NSColor
    let buttonBorder: NSColor
    let buttonText: NSColor
    let shadows: [CountdownShadow]

    static let light = CountdownTheme(
        cardTop: NSColor(srgbRed: 0.9647, green: 0.9608, blue: 0.9451, alpha: 1),   // #F6F5F1 暖白
        cardBottom: NSColor(srgbRed: 0.9647, green: 0.9608, blue: 0.9451, alpha: 1),
        border: NSColor(white: 0, alpha: 0.05),
        topHighlight: NSColor(white: 1, alpha: 0),
        bottomShade: NSColor(white: 0, alpha: 0),
        stripe: NSColor(srgbRed: 0.9490, green: 0.9451, blue: 0.9294, alpha: 1),     // 比底色暗 4/255
        ringTrack: NSColor(white: 0, alpha: 0.06),
        ringColor: NSColor(srgbRed: 0.1647, green: 0.1647, blue: 0.1804, alpha: 1),  // 比数字弱一档
        number: NSColor(srgbRed: 0.078, green: 0.078, blue: 0.086, alpha: 1),
        caption: NSColor(srgbRed: 0.078, green: 0.078, blue: 0.086, alpha: 1),
        hint: NSColor(srgbRed: 0.557, green: 0.557, blue: 0.576, alpha: 1),          // #8E8E93
        brand: NSColor(srgbRed: 0.541, green: 0.541, blue: 0.569, alpha: 1),         // #8A8A91
        buttonFill: NSColor(white: 1, alpha: 1),
        buttonFillPressed: NSColor(srgbRed: 0.9373, green: 0.9333, blue: 0.9176, alpha: 1),
        buttonBorder: NSColor(white: 0, alpha: 0.05),
        buttonText: NSColor(srgbRed: 0.078, green: 0.078, blue: 0.086, alpha: 1),
        shadows: [
            CountdownShadow(offset: CGSize(width: 0, height: -2), blur: 4,
                            color: NSColor(white: 0, alpha: 0.04)),
            CountdownShadow(offset: CGSize(width: 0, height: -12), blur: 26,
                            color: NSColor(white: 0, alpha: 0.07)),
            CountdownShadow(offset: CGSize(width: 0, height: -40), blur: 70,
                            color: NSColor(white: 0, alpha: 0.05))
        ]
    )

    static let dark = CountdownTheme(
        cardTop: NSColor(srgbRed: 0.2431, green: 0.2431, blue: 0.2706, alpha: 1),    // #3E3E45
        cardBottom: NSColor(srgbRed: 0.1373, green: 0.1373, blue: 0.1529, alpha: 1), // #232327
        border: NSColor(white: 1, alpha: 0.10),
        topHighlight: NSColor(white: 1, alpha: 0.06),
        bottomShade: NSColor(white: 0, alpha: 0.40),
        stripe: NSColor(white: 1, alpha: 0.008),
        ringTrack: NSColor(white: 1, alpha: 0.08),
        ringColor: NSColor(srgbRed: 0.8353, green: 0.8275, blue: 0.8039, alpha: 1),  // 比数字弱一档
        number: NSColor(srgbRed: 0.9647, green: 0.9608, blue: 0.9451, alpha: 1),
        caption: NSColor(srgbRed: 0.9059, green: 0.9020, blue: 0.8863, alpha: 1),
        hint: NSColor(srgbRed: 0.5569, green: 0.5569, blue: 0.5765, alpha: 1),       // #8E8E93
        brand: NSColor(srgbRed: 0.6196, green: 0.6196, blue: 0.6431, alpha: 1),
        buttonFill: NSColor(srgbRed: 0.2000, green: 0.2000, blue: 0.2275, alpha: 1),
        buttonFillPressed: NSColor(srgbRed: 0.2431, green: 0.2431, blue: 0.2706, alpha: 1),
        buttonBorder: NSColor(white: 1, alpha: 0.10),
        buttonText: NSColor(srgbRed: 0.9647, green: 0.9608, blue: 0.9451, alpha: 1),
        shadows: [
            CountdownShadow(offset: CGSize(width: 0, height: -10), blur: 22,
                            color: NSColor(white: 0, alpha: 0.26)),
            CountdownShadow(offset: CGSize(width: 0, height: -32), blur: 70,
                            color: NSColor(white: 0, alpha: 0.30))
        ]
    )

    /// 跟随系统外观（深色 → 深灰卡，浅色 → 暖白卡）
    static func resolve() -> CountdownTheme {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark ? .dark : .light
    }
}

/// 圆角卡片：自绘多层阴影 + 暖白/深灰卡面（白底带竖纹）+ 单色墨环
final class CountdownCardView: NSView {
    static let pad: CGFloat = 50
    static let cardW: CGFloat = 420
    static let cardH: CGFloat = 300

    var progress: CGFloat = 1 {
        didSet { setNeedsDisplay(Self.ringRect) }
    }

    var theme: CountdownTheme = .light {
        didSet {
            baseCache = nil
            needsDisplay = true
        }
    }

    // 环的几何：只重绘这一块，其余靠缓存的卡面位图
    static let ringCenterY: CGFloat = 178
    static let ringRadius: CGFloat = 66
    static let ringWidth: CGFloat = 8
    static var ringRect: NSRect {
        let cx = CountdownCardView.pad + CountdownCardView.cardW / 2
        let cy = CountdownCardView.pad + ringCenterY
        let rr = ringRadius + ringWidth
        return NSRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2)
    }

    override var isOpaque: Bool { false }

    /// 卡面（阴影/底色/竖纹/描边）与进度无关，画一次缓存成位图，
    /// 之后每帧只贴图 + 重画环；否则大模糊阴影每帧重算，CPU 会飙到 100% 以上
    private var baseCache: NSImage?

    private var cardRect: NSRect {
        NSRect(x: Self.pad, y: Self.pad, width: Self.cardW, height: Self.cardH)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        drawBase()
        drawRing()
    }

    private func drawBase() {
        if let cached = baseCache, cached.size == bounds.size {
            cached.draw(in: bounds)
            return
        }
        let r = cardRect
        let card = NSBezierPath(roundedRect: r, xRadius: 28, yRadius: 28)

        let img = NSImage(size: bounds.size)
        img.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high

        drawShadows(card)

        if let g = NSGradient(colors: [theme.cardTop, theme.cardBottom]) {
            g.draw(in: card, angle: 90)
        }

        if let ctx = NSGraphicsContext.current {
            ctx.saveGraphicsState()
            card.addClip()

            // 竖条暗纹：9 亮 + 9 暗，18px 周期（Smartisan OS 设置页那层）
            if let stripe = theme.stripe {
                stripe.setFill()
                var x = r.minX + 9
                while x < r.maxX {
                    NSRect(x: x, y: r.minY, width: 9, height: r.height).fill()
                    x += 18
                }
            }

            // 顶亮底暗两条 inset 边，深色卡靠它们立起来
            // 顶部天光：竖渐变淡出，比 1px 硬高光柔和
            // 注意 angle 必须是 -90：angle 90 时 NSGradient 把起始色放在底边，
            // 天光会变成"下沿最亮再硬切回底色"的一条灰带（亮色版 alpha=0 不画，所以没这问题）
            if theme.topHighlight.alphaComponent > 0.001,
               let glow = NSGradient(starting: theme.topHighlight,
                                     ending: theme.topHighlight.withAlphaComponent(0)) {
                let h: CGFloat = 3
                glow.draw(in: NSRect(x: r.minX, y: r.maxY - h, width: r.width, height: h),
                          angle: -90)
            }
            theme.bottomShade.setFill()
            NSRect(x: r.minX, y: r.minY, width: r.width, height: 1).fill()

            ctx.restoreGraphicsState()
        }

        theme.border.setStroke()
        card.lineWidth = 1
        card.stroke()

        // 轨道不随进度变化，一起进底图
        let center = NSPoint(x: r.midX, y: r.minY + Self.ringCenterY)
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: Self.ringRadius, startAngle: 0, endAngle: 360)
        track.lineWidth = Self.ringWidth
        theme.ringTrack.setStroke()
        track.stroke()

        img.unlockFocus()
        baseCache = img
        img.draw(in: bounds)
    }

    /// 多层阴影：裁掉卡片内部后逐层 fill，得到规范那三层叠加的柔影
    private func drawShadows(_ card: NSBezierPath) {
        guard !theme.shadows.isEmpty,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        let outside = NSBezierPath(rect: bounds.insetBy(dx: -60, dy: -60))
        outside.append(card)
        outside.windingRule = .evenOdd
        outside.addClip()
        for s in theme.shadows {
            ctx.saveGState()
            ctx.setShadow(offset: s.offset, blur: s.blur, color: s.color.cgColor)
            NSColor.black.setFill()
            card.fill()
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private func drawRing() {
        let p = min(max(progress, 0), 1)
        guard p > 0.002 else { return }

        let center = NSPoint(x: cardRect.midX, y: cardRect.minY + Self.ringCenterY)
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: Self.ringRadius,
                      startAngle: 90, endAngle: 90 - 360 * p, clockwise: true)
        arc.lineWidth = Self.ringWidth
        arc.lineCapStyle = .butt
        theme.ringColor.setStroke()
        arc.stroke()
    }
}

/// 卡片式按钮：1px 描边 + 按下变深、文字下沉 0.5pt
final class CapsuleButton: NSButton {
    var theme: CountdownTheme = .light {
        didSet { needsDisplay = true }
    }

    override var isHighlighted: Bool {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)

        (isHighlighted ? theme.buttonFillPressed : theme.buttonFill).setFill()
        path.fill()

        theme.buttonBorder.setStroke()
        path.lineWidth = 1
        path.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: uiFont(13, "MiSans-Medium"),
            .foregroundColor: theme.buttonText
        ]
        let s = NSAttributedString(string: title, attributes: attrs)
        let sz = s.size()
        s.draw(at: NSPoint(x: (bounds.width - sz.width) / 2,
                           y: (bounds.height - sz.height) / 2 + (isHighlighted ? -0.5 : 0)))
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
