import Cocoa
import Darwin

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let twoDigitTable: [String] = (0..<60).map { String(format: "%02d", $0) }

    private let marginRight: CGFloat = 16
    private let marginTop: CGFloat = 12

    private let settings = ClockSettings()
    private var panel: ClockPanel!
    private var clockView: ClockView!
    private var timer: DispatchSourceTimer?
    private var isProgrammaticMove = false
    private var pendingPositionSave: DispatchWorkItem?
    private var pendingTopRight: CGPoint?

    func applicationDidFinishLaunching(_ notification: Notification) {
        clockView = ClockView(frame: .zero)
        clockView.showSeconds = settings.showSeconds
        clockView.isBold = settings.isBold
        clockView.clockSize = settings.size
        clockView.menuProvider = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }

        let initialSize = ClockView.windowSize(for: settings.size, showSeconds: settings.showSeconds)
        panel = ClockPanel(contentRect: NSRect(origin: .zero, size: initialSize))
        panel.contentView = clockView
        panel.delegate = self

        applyInitialPosition()
        updateDisplayedTime(force: true)
        panel.orderFrontRegardless()
        startTimer()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWakeOrClockChange(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWakeOrClockChange(_:)),
            name: Notification.Name.NSSystemClockDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWakeOrClockChange(_:)),
            name: Notification.Name.NSSystemTimeZoneDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWakeOrClockChange(_:)),
            name: .NSCalendarDayChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        flushPendingPositionSave()
        timer?.cancel()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Positioning & Layout

    private func primaryScreen() -> NSScreen? {
        NSScreen.screens.first ?? NSScreen.main
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? primaryScreen()
    }

    private func currentVisualTopRight() -> CGPoint {
        let frame = panel.frame
        return CGPoint(
            x: frame.maxX - ClockView.padH,
            y: frame.maxY - ClockView.padTop
        )
    }

    private func applyInitialPosition() {
        let winSize = ClockView.windowSize(for: settings.size, showSeconds: settings.showSeconds)
        let visualSize = ClockView.visualSize(for: settings.size, showSeconds: settings.showSeconds)

        if settings.isAnchoredTopRight || settings.customTopRight == nil {
            guard let screen = primaryScreen() else { return }
            let vf = screen.visibleFrame
            let targetRight = vf.maxX - marginRight
            let targetTop = vf.maxY - marginTop
            setPanelFrame(targetRight: targetRight, targetTop: targetTop, visualSize: visualSize, windowSize: winSize, clampIn: vf)
        } else if let saved = settings.customTopRight, let screen = screen(containing: saved) {
            setPanelFrame(targetRight: saved.x, targetTop: saved.y, visualSize: visualSize, windowSize: winSize, clampIn: screen.visibleFrame)
        }
    }

    private func applyLayout(keepVisualTopRight: Bool) {
        let targetScreen: NSScreen?
        let targetRight: CGFloat
        let targetTop: CGFloat

        if settings.isAnchoredTopRight || !keepVisualTopRight {
            guard let screen = primaryScreen() else { return }
            targetScreen = screen
            targetRight = screen.visibleFrame.maxX - marginRight
            targetTop = screen.visibleFrame.maxY - marginTop
        } else {
            let currentTR = currentVisualTopRight()
            targetScreen = screen(containing: currentTR)
            targetRight = currentTR.x
            targetTop = currentTR.y
        }

        let winSize = ClockView.windowSize(for: settings.size, showSeconds: settings.showSeconds)
        let visualSize = ClockView.visualSize(for: settings.size, showSeconds: settings.showSeconds)

        clockView.showSeconds = settings.showSeconds
        clockView.isBold = settings.isBold
        clockView.clockSize = settings.size

        if let vf = targetScreen?.visibleFrame {
            setPanelFrame(targetRight: targetRight, targetTop: targetTop, visualSize: visualSize, windowSize: winSize, clampIn: vf)
        } else {
            isProgrammaticMove = true
            defer { isProgrammaticMove = false }
            let originX = targetRight - visualSize.width - ClockView.padH
            let originY = targetTop - visualSize.height - ClockView.padBottom
            panel.setFrame(NSRect(x: originX, y: originY, width: winSize.width, height: winSize.height), display: true)
        }

        clockView.needsDisplay = true
    }

    private func setPanelFrame(
        targetRight: CGFloat,
        targetTop: CGFloat,
        visualSize: NSSize,
        windowSize: NSSize,
        clampIn visibleFrame: NSRect
    ) {
        var originX = targetRight - visualSize.width - ClockView.padH
        var originY = targetTop - visualSize.height - ClockView.padBottom

        let minOriginX = visibleFrame.minX - ClockView.padH
        let maxOriginX = visibleFrame.maxX - visualSize.width - ClockView.padH
        let minOriginY = visibleFrame.minY - ClockView.padBottom
        let maxOriginY = visibleFrame.maxY - visualSize.height - ClockView.padBottom

        if minOriginX <= maxOriginX {
            originX = min(max(originX, minOriginX), maxOriginX)
        }
        if minOriginY <= maxOriginY {
            originY = min(max(originY, minOriginY), maxOriginY)
        }

        isProgrammaticMove = true
        defer { isProgrammaticMove = false }
        panel.setFrame(
            NSRect(x: originX, y: originY, width: windowSize.width, height: windowSize.height),
            display: true
        )
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticMove else { return }
        pendingTopRight = currentVisualTopRight()
        pendingPositionSave?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.flushPendingPositionSave()
            }
        }
        pendingPositionSave = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    private func flushPendingPositionSave() {
        pendingPositionSave?.cancel()
        pendingPositionSave = nil
        guard let point = pendingTopRight else { return }
        pendingTopRight = nil
        settings.isAnchoredTopRight = false
        settings.customTopRight = point
    }

    // MARK: - Zero-Allocation Local Time & Persistent Timer

    private func currentLocalTime() -> (hour: Int, minute: Int, second: Int, frac: Double) {
        var tv = timeval()
        gettimeofday(&tv, nil)
        var t = time_t(tv.tv_sec)
        var tm = Darwin.tm()
        localtime_r(&t, &tm)
        let h = min(max(Int(tm.tm_hour), 0), 23)
        let m = min(max(Int(tm.tm_min), 0), 59)
        let s = min(max(Int(tm.tm_sec), 0), 59)
        let frac = Double(tv.tv_usec) / 1_000_000.0
        return (h, m, s, frac)
    }

    private func updateDisplayedTime(force: Bool = false) {
        let now = currentLocalTime()
        let h = Self.twoDigitTable[now.hour]
        let m = Self.twoDigitTable[now.minute]
        let s = Self.twoDigitTable[now.second]

        var changed = force
        if clockView.hourText != h {
            clockView.hourText = h
            changed = true
        }
        if clockView.minuteText != m {
            clockView.minuteText = m
            changed = true
        }
        if clockView.secondText != s {
            clockView.secondText = s
            if settings.showSeconds {
                changed = true
            }
        }

        if changed {
            clockView.needsDisplay = true
        }
    }

    private func startTimer() {
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateDisplayedTime()
                self.scheduleNextTick()
            }
        }
        timer = source
        scheduleNextTick()
        source.resume()
    }

    private func scheduleNextTick() {
        guard let timer else { return }
        let now = currentLocalTime()
        let delay: TimeInterval
        let leeway: DispatchTimeInterval

        if settings.showSeconds {
            delay = max(0.02, 1.0 - now.frac + 0.005)
            leeway = .milliseconds(15)
        } else {
            delay = max(0.05, 60.0 - Double(now.second) - now.frac + 0.005)
            leeway = .milliseconds(100)
        }

        timer.schedule(deadline: .now() + delay, leeway: leeway)
    }

    private func refreshTimeAndReschedule() {
        updateDisplayedTime(force: true)
        scheduleNextTick()
    }

    // MARK: - Notifications

    @objc private func handleWakeOrClockChange(_ notification: Notification) {
        tzset()
        refreshTimeAndReschedule()
    }

    @objc private func handleScreenParametersChanged(_ notification: Notification) {
        if settings.isAnchoredTopRight {
            applyLayout(keepVisualTopRight: false)
        } else {
            applyLayout(keepVisualTopRight: true)
        }
    }

    // MARK: - Context Menu

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let secondsItem = NSMenuItem(title: "显示秒数", action: #selector(toggleSeconds(_:)), keyEquivalent: "")
        secondsItem.target = self
        secondsItem.state = settings.showSeconds ? .on : .off
        menu.addItem(secondsItem)

        let boldItem = NSMenuItem(title: "粗体数字", action: #selector(toggleBold(_:)), keyEquivalent: "")
        boldItem.target = self
        boldItem.state = settings.isBold ? .on : .off
        menu.addItem(boldItem)

        let sizeMenu = NSMenu()
        for size in ClockSize.allCases {
            let item = NSMenuItem(title: size.title, action: #selector(selectSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = size.rawValue
            item.state = (settings.size == size) ? .on : .off
            sizeMenu.addItem(item)
        }
        let sizeRootItem = NSMenuItem(title: "尺寸", action: nil, keyEquivalent: "")
        sizeRootItem.submenu = sizeMenu
        menu.addItem(sizeRootItem)

        menu.addItem(.separator())

        let resetItem = NSMenuItem(title: "回到右上角", action: #selector(resetToTopRight(_:)), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 MiniClock", action: #selector(quitApp(_:)), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func toggleSeconds(_ sender: NSMenuItem) {
        settings.showSeconds.toggle()
        applyLayout(keepVisualTopRight: true)
        refreshTimeAndReschedule()
    }

    @objc private func toggleBold(_ sender: NSMenuItem) {
        settings.isBold.toggle()
        clockView.isBold = settings.isBold
        clockView.needsDisplay = true
    }

    @objc private func selectSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let size = ClockSize(rawValue: raw) else {
            return
        }
        settings.size = size
        applyLayout(keepVisualTopRight: true)
    }

    @objc private func resetToTopRight(_ sender: NSMenuItem) {
        pendingPositionSave?.cancel()
        pendingPositionSave = nil
        pendingTopRight = nil
        settings.isAnchoredTopRight = true
        settings.customTopRight = nil
        applyLayout(keepVisualTopRight: false)
    }

    @objc private func quitApp(_ sender: NSMenuItem) {
        NSApp.terminate(nil)
    }
}
