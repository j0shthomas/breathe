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

// MARK: - AppDelegate

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    var overlayWindows: [NSWindow] = []
    var dismissTimer: Timer?
    var reminderTimers: [UUID: Timer] = [:]
    var reminders: [Reminder] = []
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
        for reminder in reminders {
            let id = reminder.id
            // .common mode fires in all run loop modes, including while menus/panels are active
            let timer = Timer(timeInterval: reminder.intervalMinutes * 60, repeats: true) { [weak self] _ in
                guard let self, let r = self.reminders.first(where: { $0.id == id }) else { return }
                self.showOverlay(for: r)
            }
            RunLoop.main.add(timer, forMode: .common)
            reminderTimers[id] = timer
        }
    }

    @objc func testReminder(_ sender: NSMenuItem) {
        guard let idStr = sender.representedObject as? String,
              let id = UUID(uuidString: idStr),
              let reminder = reminders.first(where: { $0.id == id }) else { return }
        showOverlay(for: reminder)
    }

    func showOverlay(for reminder: Reminder) {
        overlayWindows.forEach { $0.orderOut(nil) }
        overlayWindows = []
        dismissTimer?.invalidate()

        let inhale = reminder.inhaleSecs
        let exhale = reminder.exhaleSecs
        let cycles = reminder.cycles
        let totalCycle = inhale + exhale

        for screen in NSScreen.screens {
            let size: CGFloat = 130
            let x = screen.visibleFrame.maxX - size - 20
            let y = screen.visibleFrame.maxY - size - 20

            let win = NSWindow(
                contentRect: NSRect(x: x, y: y, width: size, height: size),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            win.level = .screenSaver
            win.backgroundColor = .clear
            win.isOpaque = false
            win.sharingType = .none
            win.ignoresMouseEvents = true
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

            let circle = NSView(frame: NSRect(origin: .zero, size: NSSize(width: size, height: size)))
            circle.wantsLayer = true
            circle.layer?.backgroundColor = reminder.nsColor.cgColor
            circle.layer?.cornerRadius = size / 2

            let label = NSTextField(labelWithString: reminder.name)
            label.font = NSFont.systemFont(ofSize: 15, weight: .light)
            label.textColor = NSColor(white: 1.0, alpha: 0.9)
            label.alignment = .center
            label.frame = NSRect(x: 0, y: size / 2 - 12, width: size, height: 24)
            circle.addSubview(label)

            win.contentView = circle
            win.orderFrontRegardless()
            overlayWindows.append(win)

            let anim = CAKeyframeAnimation(keyPath: "transform.scale")
            anim.values = [0.55, 1.0, 0.55]
            anim.keyTimes = [0, NSNumber(value: inhale / totalCycle), 1]
            anim.timingFunctions = [
                CAMediaTimingFunction(name: .easeIn),
                CAMediaTimingFunction(name: .easeOut),
            ]
            anim.duration = totalCycle
            anim.repeatCount = Float(cycles)
            anim.fillMode = .forwards
            anim.isRemovedOnCompletion = false
            circle.layer?.add(anim, forKey: "pulse")
        }

        let dt = Timer(timeInterval: totalCycle * Double(cycles), repeats: false) { [weak self] _ in
            self?.overlayWindows.forEach { $0.orderOut(nil) }
        }
        RunLoop.main.add(dt, forMode: .common)
        dismissTimer = dt
    }

    func remindersDidUpdate(_ updated: [Reminder]) {
        reminders = updated
        saveReminders(reminders)
        startTimers()
        rebuildMenu()
    }

    @objc func resetTimers() { startTimers() }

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
