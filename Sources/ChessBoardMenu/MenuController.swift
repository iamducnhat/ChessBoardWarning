import AppKit
import BoardVision

@MainActor
final class MenuController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let capture = ScreenCaptureService()
    private let outline = BoardOutline()
    private let statusLine = NSMenuItem()
    private let permissionItem = NSMenuItem()
    private let pauseItem = NSMenuItem()
    private let focusLine = NSMenuItem()
    private let pinItem = NSMenuItem()
    private let pinned = PinnedReadoutPanel()
    private var pinGesture: StatusItemPinGesture?
    private let reminderItem = NSMenuItem()
    private let autoItem = NSMenuItem()
    private let whiteItem = NSMenuItem()
    private let blackItem = NSMenuItem()
    private var side = PlayerSide.load(from: .standard)
    private var automaticSide = AutomaticBoardSide()
    private var resolvedSide: Bool?
    private var white = true
    private lazy var hover = HoverReminder(white: white)
    private let mouse = BoardMouseMonitor()
    private var pointerTimer: Timer?
    private var lastReadout: HoverReminder.Readout?
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var lastBoardFrame: CGRect?
    private var previousBoard: (display: CGDirectDisplayID, frame: CGRect)?
    private var lastCaptureAttempt = -Double.infinity
    private var scanning = false
    private var paused = false
    private var revision = 0
    private var permissionRequested = UserDefaults.standard.bool(forKey: "permissionRequested")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.image = Self.checkerIcon()
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.setAccessibilityLabel("Chess Board Warning")

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        focusLine.isEnabled = false
        menu.addItem(focusLine)
        menu.addItem(.separator())
        pinItem.target = self
        pinItem.action = #selector(togglePinnedPanel)
        menu.addItem(pinItem)
        permissionItem.target = self
        permissionItem.action = #selector(allowCapture)
        menu.addItem(permissionItem)
        pauseItem.target = self
        pauseItem.action = #selector(togglePause)
        menu.addItem(pauseItem)
        reminderItem.title = "Hover reminders"
        reminderItem.target = self
        reminderItem.action = #selector(toggleReminder)
        hover.enabled = !UserDefaults.standard.bool(forKey: "reminderDisabled")
        menu.addItem(reminderItem)
        let colorMenu = NSMenu()
        for (entry, title, choice) in [(autoItem, "Automatic", PlayerSide.automatic), (whiteItem, "White", .white), (blackItem, "Black", .black)] {
            entry.title = title
            entry.representedObject = choice.rawValue
            entry.target = self
            entry.action = #selector(changeColor(_:))
            colorMenu.addItem(entry)
        }
        let color = NSMenuItem(title: "Playing as", action: nil, keyEquivalent: "")
        menu.addItem(color)
        color.submenu = colorMenu
        menu.addItem(.separator())
        let practiceNote = NSMenuItem(title: "Offline practice recommended", action: nil, keyEquivalent: "")
        practiceNote.isEnabled = false
        menu.addItem(practiceNote)
        menu.addItem(withTitle: "Quit Chess Board Warning", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        pinGesture = StatusItemPinGesture(item: item, menu: menu) { [weak self] point in
            self?.pinned.pin(at: point)
        }
        pinGesture?.install()
        pinned.onPinChange = { [weak self] in
            self?.refreshPinItem()
            self?.refreshPinnedReadout()
        }
        pinned.restore()

        mouse.start(ignoringLocalWindow: { [weak self] window in
            guard let self, let window else { return false }
            return self.pinned.owns(window) || window === self.statusItem?.button?.window
        }) { [weak self] type, point, time in
            self?.handleClick(type, at: point, time: time)
        }

        updateStatus("Searching for a board…")
        scan()
        refreshControls()
        let pointerTimer = Timer(timeInterval: 0.045, target: self, selector: #selector(samplePointer), userInfo: nil, repeats: true)
        RunLoop.main.add(pointerTimer, forMode: .common)
        self.pointerTimer = pointerTimer
        let timer = Timer(timeInterval: 0.33, target: self, selector: #selector(scan), userInfo: nil, repeats: true)
        timer.tolerance = 0.035
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func applicationWillTerminate(_ notification: Notification) {
        revision += 1
        timer?.invalidate()
        pointerTimer?.invalidate()
        pinned.flushPlacement()
        pinGesture?.invalidate()
        mouse.stop()
        hover.clear()
        outline.hide()
    }

    func menuWillOpen(_ menu: NSMenu) { refreshControls() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        pinned.pin(at: nil)
        return false
    }

    @objc private func togglePinnedPanel() {
        if pinned.isPinned { pinned.unpin() } else { pinned.pin(at: nil) }
    }

    private func refreshPinItem() {
        pinItem.title = pinned.isPinned ? "Unpin readout" : "Pin readout"
    }

    private func refreshPinnedReadout() {
        guard pinned.isPinned else { return }
        guard lastBoardFrame != nil, !paused else {
            pinned.update(title: statusLine.title.isEmpty ? "Searching for a board…" : statusLine.title,
                          detail: "", warning: false)
            return
        }
        if let reading = lastReadout, !reading.title.isEmpty {
            pinned.update(title: reading.title,
                          detail: reading.warning ? ReminderBadge.message : reading.detail,
                          warning: reading.warning)
        } else {
            pinned.update(title: "Board found", detail: focusStatus, warning: false)
        }
    }

    private func refreshControls() {
        let allowed = capture.hasScreenRecordingAccess
        permissionItem.title = permissionRequested ? "Open Screen Recording Settings…" : "Allow Screen Recording…"
        permissionItem.isHidden = allowed
        pauseItem.isHidden = !allowed
        autoItem.state = side == .automatic ? .on : .off
        autoItem.title = side == .automatic ? resolvedSide.map { $0 ? "Automatic · White" : "Automatic · Black" } ?? "Automatic" : "Automatic"
        whiteItem.state = side == .white ? .on : .off
        blackItem.state = side == .black ? .on : .off
        reminderItem.state = hover.enabled ? .on : .off
        focusLine.title = focusStatus
        refreshPinItem()
        pauseItem.title = paused ? "Resume detection" : "Pause detection"
    }

    @objc private func changeColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let choice = PlayerSide(rawValue: raw),
              choice != side else { return }
        side = choice
        side.save(to: .standard)
        revision += 1
        automaticSide = AutomaticBoardSide()
        resolvedSide = nil
        hover.forgetFrame()
        lastCaptureAttempt = -.infinity
        samplePointer()
        refreshControls()
        scan()
    }

    @objc private func toggleReminder() {
        hover.enabled.toggle()
        UserDefaults.standard.set(!hover.enabled, forKey: "reminderDisabled")
        samplePointer()
        refreshControls()
    }

    @objc private func samplePointer() {
        let point = NSEvent.mouseLocation
        let reading = hover.readPointer(at: pinned.contains(point) ? nil : point)
        let focusChanged = focusLine.title != focusStatus
        if focusChanged { focusLine.title = focusStatus }
        guard reading != lastReadout || focusChanged else { return }
        lastReadout = reading
        let title = (reading.warning ? "⚠ " : "") + reading.title
        statusItem?.button?.title = title.isEmpty ? "" : " " + title
        updateTooltip()
        refreshPinnedReadout()
    }

    private var focusStatus: String {
        if lastBoardFrame != nil && resolvedSide == nil && side == .automatic {
            return "Detecting board orientation · choose White or Black"
        }
        return hover.status
    }

    private func handleClick(_ type: NSEvent.EventType, at point: CGPoint, time: TimeInterval) {
        guard !paused, resolvedSide != nil else { return }
        if type == .leftMouseDown {
            hover.pointerDown(at: point, time: time)
        } else {
            hover.pointerUp(at: point, time: time)
        }
        samplePointer()
    }

    private func forgetBoard() {
        resolvedSide = nil
        automaticSide = AutomaticBoardSide()
        lastBoardFrame = nil
        hover.forgetFrame()
        outline.hide()
    }

    private func updateTooltip() {
        var message = "Chess Board Warning · " + statusLine.title
        if let reading = lastReadout, !reading.title.isEmpty { message += " · " + reading.detail }
        if lastReadout?.warning == true { message += " · " + ReminderBadge.message }
        statusItem?.button?.toolTip = message
        statusItem?.button?.setAccessibilityValue(message)
    }

    @objc private func allowCapture() {
        if !permissionRequested {
            permissionRequested = true
            UserDefaults.standard.set(true, forKey: "permissionRequested")
            capture.requestScreenRecordingAccess()
        } else if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(settings)
        }
        scan()
    }

    @objc private func togglePause() {
        paused.toggle()
        revision += 1
        refreshControls()
        if paused {
            hover.clear()
            forgetBoard()
            samplePointer()
            updateStatus("Detection paused")
        } else {
            updateStatus("Searching for a board…")
            scan()
        }
    }

    @objc private func scan() {
        guard !paused, !scanning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let overBoard = lastBoardFrame?.contains(NSEvent.mouseLocation) == true
        guard now - lastCaptureAttempt >= (overBoard ? 0.23 : 1.05) else { return }
        lastCaptureAttempt = now
        guard capture.hasScreenRecordingAccess else {
            forgetBoard()
            updateStatus("Screen Recording needed")
            return
        }

        scanning = true
        let currentRevision = revision
        Task {
            defer { scanning = false }
            do {
                let capturedAt = ProcessInfo.processInfo.systemUptime
                let screens = try await capture.captureScreens()
                guard currentRevision == revision else { return }
                let winner = await Task.detached(priority: .utility) {
                    CapturedBoard.largest(on: screens)
                }.value

                guard currentRevision == revision else { return }
                if let winner {
                    let changedBoard = previousBoard.map {
                        $0.display != winner.displayID || !$0.frame.intersects(winner.frame)
                    } ?? true
                    if changedBoard {
                        automaticSide = AutomaticBoardSide()
                        hover.clear()
                    }
                    previousBoard = (winner.displayID, winner.frame)
                    lastBoardFrame = winner.frame
                    outline.show(winner.frame)
                    updateStatus("Board found · \(Int(winner.frame.width.rounded())) × \(Int(winner.frame.height.rounded())) pt")
                    resolvedSide = side.whiteAtBottom ?? automaticSide.observe(winner.marks?.inferredWhiteAtBottom)
                    guard let resolvedSide else {
                        hover.forgetFrame()
                        samplePointer()
                        return
                    }
                    if white != resolvedSide {
                        white = resolvedSide
                        hover.clear(white: white)
                    }
                    await hover.inspect(winner, capturedAt: capturedAt)
                    samplePointer()
                } else {
                    forgetBoard()
                    updateStatus("No board found")
                }
            } catch {
                guard currentRevision == revision else { return }
                forgetBoard()
                updateStatus(capture.hasScreenRecordingAccess ? "Could not read the screen · retrying" : "Screen Recording needed")
            }
        }
    }

    private func updateStatus(_ message: String) {
        guard statusLine.title != message else { return }
        statusLine.title = message
        updateTooltip()
        refreshPinnedReadout()
    }

    private static func checkerIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let border = NSBezierPath(roundedRect: CGRect(x: 1.5, y: 1.5, width: 15, height: 15), xRadius: 1, yRadius: 1)
            border.lineWidth = 1
            border.stroke()
            for y in 0..<4 {
                for x in 0..<4 where (x + y).isMultiple(of: 2) {
                    NSBezierPath(rect: CGRect(x: 2 + CGFloat(x) * 3.5, y: 2 + CGFloat(y) * 3.5, width: 3.5, height: 3.5)).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
