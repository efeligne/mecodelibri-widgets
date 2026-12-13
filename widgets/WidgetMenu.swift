import AppKit
import Observation
import ServiceManagement

@MainActor
@Observable
final class WidgetSettings {
    static let refreshIntervals: [Double] = [0.5, 1, 2, 5, 10]

    var adaptiveContrast: Bool {
        didSet { defaults.set(adaptiveContrast, forKey: "adaptiveContrast") }
    }

    var refreshInterval: Double {
        didSet { defaults.set(refreshInterval, forKey: "refreshInterval") }
    }

    var pauseInLowPowerMode: Bool {
        didSet { defaults.set(pauseInLowPowerMode, forKey: "pauseInLowPowerMode") }
    }

    var pauseOnBatteryPower: Bool {
        didSet { defaults.set(pauseOnBatteryPower, forKey: "pauseOnBatteryPower") }
    }

    var liquidGlass: Bool {
        didSet { defaults.set(liquidGlass, forKey: "liquidGlass") }
    }

    var hideDockIcon: Bool {
        didSet { defaults.set(hideDockIcon, forKey: "hideDockIcon") }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "adaptiveContrast": true,
            "refreshInterval": 2.0,
            "pauseInLowPowerMode": true,
            "pauseOnBatteryPower": false,
            "liquidGlass": false,
            "hideDockIcon": false
        ])
        adaptiveContrast = defaults.bool(forKey: "adaptiveContrast")
        let interval = defaults.double(forKey: "refreshInterval")
        refreshInterval = Self.refreshIntervals.contains(interval) ? interval : 2
        pauseInLowPowerMode = defaults.bool(forKey: "pauseInLowPowerMode")
        pauseOnBatteryPower = defaults.bool(forKey: "pauseOnBatteryPower")
        liquidGlass = defaults.bool(forKey: "liquidGlass")
        hideDockIcon = defaults.bool(forKey: "hideDockIcon")
    }
}

@MainActor
final class WidgetMenu: NSObject, NSMenuDelegate {
    private let settings: WidgetSettings
    private let statusItem: NSStatusItem
    private let loginService = SMAppService.mainApp
    private let settingsChanged: () -> Void
    private let contrastStatus: () -> (message: String?, needsPermission: Bool)
    private let requestCapturePermission: () -> Void
    private var loginError: String?

    init(
        settings: WidgetSettings,
        settingsChanged: @escaping () -> Void,
        contrastStatus: @escaping () -> (message: String?, needsPermission: Bool),
        requestCapturePermission: @escaping () -> Void
    ) {
        self.settings = settings
        self.settingsChanged = settingsChanged
        self.contrastStatus = contrastStatus
        self.requestCapturePermission = requestCapturePermission
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        let image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Widgets")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "Widgets"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        settingsChanged()
        menu.removeAllItems()

        let loginStatus = loginService.status
        let loginItem = item("Launch at Login", action: #selector(toggleLogin))
        switch loginStatus {
        case .enabled: loginItem.state = .on
        case .requiresApproval: loginItem.state = .mixed
        default: loginItem.state = .off
        }
        menu.addItem(loginItem)
        if loginStatus == .requiresApproval {
            menu.addItem(item("Open Login Items Settings…", action: #selector(openLoginSettings)))
        }
        if let loginError {
            menu.addItem(NSMenuItem(title: loginError, action: nil, keyEquivalent: ""))
        }

        menu.addItem(.separator())
        menu.addItem(item("Adaptive Contrast", toggle: \.adaptiveContrast))
        let status = contrastStatus()
        if let message = status.message {
            menu.addItem(NSMenuItem(title: message, action: nil, keyEquivalent: ""))
        }
        if status.needsPermission {
            menu.addItem(item("Allow Screen Recording…", action: #selector(allowCapture)))
        }

        let intervalMenu = NSMenu(title: "Refresh Interval")
        for interval in WidgetSettings.refreshIntervals {
            let option = item("\(interval.formatted()) s", action: #selector(selectInterval(_:)))
            option.representedObject = interval
            option.state = settings.refreshInterval == interval ? .on : .off
            intervalMenu.addItem(option)
        }
        let intervalItem = NSMenuItem(title: "Refresh Interval", action: nil, keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)
        menu.addItem(item("Pause in Low Power Mode", toggle: \.pauseInLowPowerMode))
        menu.addItem(item("Pause on Battery Power", toggle: \.pauseOnBatteryPower))

        menu.addItem(.separator())
        menu.addItem(item("Liquid Glass Background", toggle: \.liquidGlass))
        menu.addItem(item("Hide Dock Icon", toggle: \.hideDockIcon))
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Widgets", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApplication.shared
        menu.addItem(quit)
    }

    private func item(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func item(_ title: String, toggle keyPath: ReferenceWritableKeyPath<WidgetSettings, Bool>) -> NSMenuItem {
        let item = item(title, action: #selector(toggleSetting(_:)))
        item.representedObject = keyPath
        item.state = settings[keyPath: keyPath] ? .on : .off
        return item
    }

    @objc private func toggleSetting(_ sender: NSMenuItem) {
        guard let keyPath = sender.representedObject as? ReferenceWritableKeyPath<WidgetSettings, Bool> else { return }
        settings[keyPath: keyPath].toggle()
        settingsChanged()
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        guard let interval = sender.representedObject as? Double else { return }
        settings.refreshInterval = interval
        settingsChanged()
    }

    @objc private func toggleLogin() {
        loginError = nil
        do {
            switch loginService.status {
            case .enabled, .requiresApproval: try loginService.unregister()
            default: try loginService.register()
            }
        } catch {
            loginError = "Couldn’t change launch at login"
        }
    }

    @objc private func openLoginSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    @objc private func allowCapture() {
        requestCapturePermission()
    }
}
