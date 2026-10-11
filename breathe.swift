import Cocoa

// MARK: - Model

struct Reminder: Codable {
    var id: UUID
    var name: String
    var intervalMinutes: Double
    var red: Double
    var green: Double
    var blue: Double
    var inhaleSecs: Double
    var exhaleSecs: Double
    var cycles: Int

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 0.8)
    }

    static var defaultReminder: Reminder {
        Reminder(id: UUID(), name: "breathe", intervalMinutes: 5,
                 red: 0.38, green: 0.65, blue: 0.95,
                 inhaleSecs: 4, exhaleSecs: 4, cycles: 3)
    }
}

// MARK: - Persistence

private let kReminders = "reminders_v2"

func loadReminders() -> [Reminder] {
    guard let data = UserDefaults.standard.data(forKey: kReminders),
          let reminders = try? JSONDecoder().decode([Reminder].self, from: data),
          !reminders.isEmpty else {
        return [.defaultReminder]
    }
    return reminders
}

func saveReminders(_ reminders: [Reminder]) {
    if let data = try? JSONEncoder().encode(reminders) {
        UserDefaults.standard.set(data, forKey: kReminders)
    }
}

// MARK: - Anti-habituation
//
// The brain habituates to a *predictable* stimulus, so a fixed-interval overlay in a
// fixed corner in a fixed colour stops reaching attention after a few dozen firings.
// Two defences: vary every dimension so there is no stable pattern to learn, and make
// ignoring one cost something (it escalates until acknowledged instead of auto-hiding).

private let kIntervalJitter   = 0.4                 // ±40% on the configured interval
private let kHueJitter        = 25.0                // degrees of hue rotation either side
private let kSizeRange        = 110.0...170.0       // opening diameter
private let kStage1Growth: CGFloat = 1.6            // multiplier when it starts escalating
private let kStage2Size: CGFloat   = 340            // diameter once centred
private let kStage2Delay      = 10.0                // seconds at stage 1 before the screen dims
private let kMaxHold          = 120.0               // give up — you're probably away from the desk
// The breath is the one thing that must NOT vary: it's the rhythm you entrain to, and
// transform.scale is proportional, so a fixed scale range makes a big circle's edge
// travel further in the same 4s and read as faster. Fix the travel, derive the scale.
private let kBreathTravel: CGFloat = 28             // px the radius moves, at any diameter

private enum Corner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    func origin(in frame: NSRect, size: CGFloat, inset: CGFloat = 20) -> NSPoint {
        switch self {
        case .topLeft:     return NSPoint(x: frame.minX + inset,        y: frame.maxY - size - inset)
        case .topRight:    return NSPoint(x: frame.maxX - size - inset, y: frame.maxY - size - inset)
        case .bottomLeft:  return NSPoint(x: frame.minX + inset,        y: frame.minY + inset)
        case .bottomRight: return NSPoint(x: frame.maxX - size - inset, y: frame.minY + inset)
        }
    }
}

extension NSColor {
    /// Rotates the hue a random amount so no two firings are quite the same colour.
    func jitteredHue(by degrees: Double) -> NSColor {
        guard let c = usingColorSpace(.deviceRGB) else { return self }
        var h = c.hueComponent + CGFloat(Double.random(in: -degrees...degrees) / 360)
        h = h.truncatingRemainder(dividingBy: 1)
        if h < 0 { h += 1 }
        return NSColor(hue: h, saturation: c.saturationComponent,
                       brightness: c.brightnessComponent, alpha: c.alphaComponent)
    }
}

/// The breathing circle. Clickable, with a round hit area and self-relayout so the
/// escalation stages can just resize the window.
final class CircleView: NSView {
    var onClick: (() -> Void)?
    private let titleLabel = NSTextField(labelWithString: "")
    private let hintLabel  = NSTextField(labelWithString: "click to dismiss")

    init(title: String, color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor

        titleLabel.stringValue = title
        titleLabel.textColor = NSColor(white: 1, alpha: 0.9)
        titleLabel.alignment = .center

        hintLabel.textColor = NSColor(white: 1, alpha: 0.6)
        hintLabel.alignment = .center
        hintLabel.isHidden = true

        addSubview(titleLabel)
        addSubview(hintLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    func showHint() {
        hintLabel.isHidden = false
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.width / 2

        // Scale type with the circle so escalated stages don't look like a blown-up badge
        let scale = min(max(bounds.width / 130, 1), 2)
        titleLabel.font = .systemFont(ofSize: 15 * scale, weight: .light)
        hintLabel.font  = .systemFont(ofSize: 11 * scale, weight: .light)

        let titleH = titleLabel.intrinsicContentSize.height
        let hintH  = hintLabel.intrinsicContentSize.height
        let gap: CGFloat = 4
        let block = titleH + (hintLabel.isHidden ? 0 : hintH + gap)

        var y = bounds.midY + block / 2 - titleH
        titleLabel.frame = NSRect(x: 0, y: y, width: bounds.width, height: titleH)
        if !hintLabel.isHidden {
            y -= hintH + gap
            hintLabel.frame = NSRect(x: 0, y: y, width: bounds.width, height: hintH)
        }
    }

    // Clicks inside the window's square corners but outside the circle fall through
    // to the app underneath, so the overlay never creates a dead zone.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return hypot(p.x - bounds.midX, p.y - bounds.midY) <= bounds.width / 2 ? self : nil
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
}

// MARK: - AppDelegate

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    var overlayPanels: [NSPanel] = []
    var dimWindows: [NSWindow] = []
    var stageTimers: [Timer] = []
    var reminderTimers: [UUID: Timer] = [:]
    var reminders: [Reminder] = []
    var currentReminder: Reminder?
    var prefsController: PreferencesController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        reminders = loadReminders()
        setupStatusItem()
        startTimers()
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.title = "🌬"
        statusItem?.button?.toolTip = "Movement reminders"
        rebuildMenu()
    }

    func rebuildMenu() {
        let menu = NSMenu()
        for reminder in reminders {
            let item = NSMenuItem(title: "Test: \(reminder.name)", action: #selector(testReminder(_:)), keyEquivalent: "")
            item.representedObject = reminder.id.uuidString
            menu.addItem(item)
        }
        if !reminders.isEmpty { menu.addItem(.separator()) }
        // Resets every countdown to its full interval — handy when you sit back down
        menu.addItem(NSMenuItem(title: "Reset Timers", action: #selector(resetTimers), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Preferences…", action: #selector(showPreferences), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    func startTimers() {
        reminderTimers.values.forEach { $0.invalidate() }
        reminderTimers = [:]
        reminders.forEach { scheduleNext(for: $0.id) }
    }

    /// One-shot timer that reschedules itself with a fresh random delay each time, so the
    /// firings never land on a grid you can learn to anticipate.
    func scheduleNext(for id: UUID) {
        guard let reminder = reminders.first(where: { $0.id == id }) else { return }
        let base = reminder.intervalMinutes * 60
        let delay = base * Double.random(in: (1 - kIntervalJitter)...(1 + kIntervalJitter))

        // .common mode fires in all run loop modes, including while menus/panels are active
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, let r = self.reminders.first(where: { $0.id == id }) else { return }
            self.showOverlay(for: r)
            self.scheduleNext(for: id)
        }
        RunLoop.main.add(timer, forMode: .common)
        reminderTimers[id] = timer
    }

    @objc func testReminder(_ sender: NSMenuItem) {
        guard let idStr = sender.representedObject as? String,
              let id = UUID(uuidString: idStr),
              let reminder = reminders.first(where: { $0.id == id }) else { return }
        showOverlay(for: reminder, force: true)
    }

    func showOverlay(for reminder: Reminder, force: Bool = false) {
        // An unacknowledged overlay already stands — let it keep escalating rather than
        // resetting it, otherwise the next firing quietly makes ignoring one free again.
        guard force || overlayPanels.isEmpty else { return }
        dismissOverlay()

        let size = CGFloat(Double.random(in: kSizeRange))
        let corner = Corner.allCases.randomElement() ?? .topRight
        let color = reminder.nsColor.jitteredHue(by: kHueJitter)
        currentReminder = reminder

        for screen in NSScreen.screens {
            let frame = NSRect(origin: corner.origin(in: screen.visibleFrame, size: size),
                               size: NSSize(width: size, height: size))
            let panel = makeOverlayPanel(frame: frame)
            let circle = CircleView(title: reminder.name, color: color)
            circle.onClick = { [weak self] in self?.dismissOverlay() }
            panel.contentView = circle
            panel.orderFrontRegardless()
            pulse(circle, reminder: reminder, diameter: size)
            overlayPanels.append(panel)
        }

        // You've had the full guided breath and still not acknowledged it — start escalating
        let guided = (reminder.inhaleSecs + reminder.exhaleSecs) * Double(reminder.cycles)
        scheduleStage(after: guided) { [weak self] in self?.escalate() }
    }

    /// Non-activating so a click acknowledges the reminder without pulling focus out of
    /// whatever you're typing in.
    private func makeOverlayPanel(frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.sharingType = .none
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return panel
    }

    private func pulse(_ view: NSView, reminder: Reminder, diameter: CGFloat) {
        let total = reminder.inhaleSecs + reminder.exhaleSecs
        let radius = diameter / 2
        let minScale = max(0.3, (radius - kBreathTravel) / radius)

        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        anim.values = [minScale, 1.0, minScale]
        anim.keyTimes = [0, NSNumber(value: reminder.inhaleSecs / total), 1]
        anim.timingFunctions = [
            CAMediaTimingFunction(name: .easeIn),
            CAMediaTimingFunction(name: .easeOut),
        ]
        anim.duration = total
        // Loops until acknowledged — a frozen blob is exactly what the eye learns to skip
        anim.repeatCount = .greatestFiniteMagnitude
        view.layer?.add(anim, forKey: "pulse")
    }

    // MARK: Escalation

    /// Stage 1: drop every screen but the one you're looking at, then grow and drift inward.
    private func escalate() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                        ?? NSScreen.main,
              let panel = overlayPanels.first(where: { $0.screen == screen }) ?? overlayPanels.first
        else { return }

        overlayPanels.filter { $0 != panel }.forEach { $0.orderOut(nil) }
        overlayPanels = [panel]

        (panel.contentView as? CircleView)?.showHint()
        move(panel, to: panel.frame.width * kStage1Growth, on: screen, fraction: 0.45)

        scheduleStage(after: kStage2Delay) { [weak self] in self?.dimScreen(panel, on: screen) }
    }

    /// Stage 2: centred, large, and the rest of the screen dims. Holds until acknowledged.
    private func dimScreen(_ panel: NSPanel, on screen: NSScreen) {
        let dim = NSWindow(contentRect: screen.frame, styleMask: .borderless,
                           backing: .buffered, defer: false)
        dim.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        dim.backgroundColor = .black
        dim.isOpaque = false
        dim.alphaValue = 0
        dim.hasShadow = false
        dim.sharingType = .none
        dim.ignoresMouseEvents = true   // never block the app underneath; only the circle takes clicks
        dim.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        dim.orderFrontRegardless()
        dimWindows.append(dim)

        panel.orderFrontRegardless()    // keep the circle above the dim
        move(panel, to: kStage2Size, on: screen, fraction: 1)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 1.2
            dim.animator().alphaValue = 0.35
        }

        scheduleStage(after: kMaxHold) { [weak self] in self?.dismissOverlay() }
    }

    /// Resizes to `size` while drifting `fraction` of the way to the screen centre.
    private func move(_ panel: NSPanel, to size: CGFloat, on screen: NSScreen, fraction: CGFloat) {
        let from = NSPoint(x: panel.frame.midX - size / 2, y: panel.frame.midY - size / 2)
        let to   = NSPoint(x: screen.frame.midX - size / 2, y: screen.frame.midY - size / 2)
        let origin = NSPoint(x: from.x + (to.x - from.x) * fraction,
                             y: from.y + (to.y - from.y) * fraction)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.8
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(NSRect(origin: origin, size: NSSize(width: size, height: size)),
                                      display: true)
        }

        // Bigger window, same breath: recompute the scale for the new diameter, or the
        // escalated circle would appear to breathe ~3x faster.
        if let circle = panel.contentView as? CircleView, let r = currentReminder {
            pulse(circle, reminder: r, diameter: size)
        }
    }

    private func scheduleStage(after delay: TimeInterval, _ body: @escaping () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in body() }
        RunLoop.main.add(timer, forMode: .common)
        stageTimers.append(timer)
    }

    func dismissOverlay() {
        stageTimers.forEach { $0.invalidate() }
        stageTimers = []
        overlayPanels.forEach { $0.orderOut(nil) }
        overlayPanels = []
        dimWindows.forEach { $0.orderOut(nil) }
        dimWindows = []
    }

    func remindersDidUpdate(_ updated: [Reminder]) {
        reminders = updated
        saveReminders(reminders)
        startTimers()
        rebuildMenu()
    }

    @objc func resetTimers() {
        dismissOverlay()
        startTimers()
    }

    @objc func showPreferences() {
        if prefsController == nil {
            prefsController = PreferencesController(appDelegate: self)
        }
        NSApp.activate(ignoringOtherApps: true)
        prefsController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func quit() { NSApp.terminate(nil) }
}

// MARK: - Preferences

class PreferencesController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    weak var appDelegate: AppDelegate?
    var tableView: NSTableView!
    var reminders: [Reminder] = []
    var currentReminder: Reminder?

    init(appDelegate: AppDelegate) {
        let win = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 300),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Reminders"
        win.center()
        super.init(window: win)
        self.appDelegate = appDelegate
        self.reminders = appDelegate.reminders
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    func buildUI() {
        guard let content = window?.contentView else { return }

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        tableView = NSTableView()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 34
        tableView.autoresizingMask = [.width]

        for (id, title, width): (String, String, CGFloat) in [
            ("color",    "",            44),
            ("name",     "Name",       140),
            ("interval", "Every",       80),
            ("inhale",   "Inhale (s)",  80),
            ("exhale",   "Exhale (s)",  80),
            ("cycles",   "Cycles",      60),
        ] {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.resizingMask = .userResizingMask
            tableView.addTableColumn(col)
        }

        scroll.documentView = tableView

        let addBtn    = rowButton("+ Add",  #selector(addReminder))
        let editBtn   = rowButton("Edit",   #selector(editReminder))
        let removeBtn = rowButton("Remove", #selector(removeReminder))
        let closeBtn  = rowButton("Close",  #selector(closePrefs))

        let bar = NSStackView(views: [addBtn, editBtn, removeBtn, NSView(), closeBtn])
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.spacing = 8
        bar.distribution = .fill

        content.addSubview(scroll)
        content.addSubview(bar)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -12),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            bar.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    private func rowButton(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    // MARK: NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int { reminders.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let r = reminders[row]
        switch tableColumn?.identifier.rawValue {
        case "color":
            let swatch = NSView(frame: NSRect(x: 12, y: 7, width: 20, height: 20))
            swatch.wantsLayer = true
            swatch.layer?.backgroundColor = r.nsColor.withAlphaComponent(1).cgColor
            swatch.layer?.cornerRadius = 10
            let wrapper = NSView(frame: NSRect(x: 0, y: 0, width: 44, height: 34))
            wrapper.addSubview(swatch)
            return wrapper
        case "name":     return labelCell(r.name)
        case "interval": return labelCell("\(r.intervalMinutes) min")
        case "inhale":   return labelCell("\(r.inhaleSecs)s")
        case "exhale":   return labelCell("\(r.exhaleSecs)s")
        case "cycles":   return labelCell("\(r.cycles)")
        default:         return nil
        }
    }

    private func labelCell(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = .systemFont(ofSize: 13)
        return f
    }

    // MARK: Actions

    @objc func addReminder() {
        presentEditSheet(existing: nil) { [weak self] reminder in
            self?.reminders.append(reminder)
            self?.tableView.reloadData()
            self?.appDelegate?.remindersDidUpdate(self?.reminders ?? [])
        }
    }

    @objc func editReminder() {
        let row = tableView.selectedRow
        guard row >= 0 else { return }
        presentEditSheet(existing: reminders[row]) { [weak self] updated in
            self?.reminders[row] = updated
            self?.tableView.reloadData()
            self?.appDelegate?.remindersDidUpdate(self?.reminders ?? [])
        }
    }

    @objc func removeReminder() {
        let row = tableView.selectedRow
        guard row >= 0 else { return }
        reminders.remove(at: row)
        tableView.reloadData()
        appDelegate?.remindersDidUpdate(reminders)
    }

    @objc func closePrefs() { window?.close() }

    // MARK: Edit sheet

    func presentEditSheet(existing: Reminder?, completion: @escaping (Reminder) -> Void) {
        let nameField     = editField(existing?.name ?? "")
        let intervalField = editField(existing.map { String($0.intervalMinutes) } ?? "5")
        let inhaleField   = editField(existing.map { String($0.inhaleSecs) }     ?? "4")
        let exhaleField   = editField(existing.map { String($0.exhaleSecs) }     ?? "4")
        let cyclesField   = editField(existing.map { String($0.cycles) }         ?? "3")

        let colorWell = NSColorWell()
        colorWell.color = existing.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
                        ?? NSColor(srgbRed: 0.38, green: 0.65, blue: 0.95, alpha: 1)

        let rows: [(String, NSView)] = [
            ("Name:",           nameField),
            ("Interval (min):", intervalField),
            ("Color:",          colorWell),
            ("Inhale (sec):",   inhaleField),
            ("Exhale (sec):",   exhaleField),
            ("Cycles:",         cyclesField),
        ]

        let rowH: CGFloat = 30
        let labelW: CGFloat = 120
        let fieldW: CGFloat = 130
        let totalH = CGFloat(rows.count) * rowH + 8
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: labelW + fieldW + 10, height: totalH))

        for (i, (title, view)) in rows.enumerated() {
            let y = totalH - CGFloat(i + 1) * rowH
            let lbl = NSTextField(labelWithString: title)
            lbl.frame = NSRect(x: 0, y: y + 5, width: labelW, height: 20)
            lbl.alignment = .right
            view.frame = NSRect(x: labelW + 8, y: y + 2, width: fieldW, height: 26)
            accessory.addSubview(lbl)
            accessory.addSubview(view)
        }

        let alert = NSAlert()
        alert.messageText = existing == nil ? "Add Reminder" : "Edit Reminder"
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let name     = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        let interval = max(0.5, Double(intervalField.stringValue) ?? 5)
        let inhale   = max(1,   Double(inhaleField.stringValue)   ?? 4)
        let exhale   = max(1,   Double(exhaleField.stringValue)   ?? 4)
        let cycles   = max(1,   Int(cyclesField.stringValue)      ?? 3)
        let c        = colorWell.color.usingColorSpace(.sRGB) ?? colorWell.color

        completion(Reminder(
            id: existing?.id ?? UUID(),
            name: name.isEmpty ? "reminder" : name,
            intervalMinutes: interval,
            red:   Double(c.redComponent),
            green: Double(c.greenComponent),
            blue:  Double(c.blueComponent),
            inhaleSecs: inhale,
            exhaleSecs: exhale,
            cycles: cycles
        ))
    }

    private func editField(_ value: String) -> NSTextField {
        let f = NSTextField()
        f.stringValue = value
        return f
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
