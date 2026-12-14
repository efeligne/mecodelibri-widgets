import AppKit
import Observation
import ServiceManagement

@MainActor
@Observable
final class WidgetSettings {
    static let refreshIntervals: [Double] = [0.5, 1, 2, 5, 10]

    var contrastMode: ContrastMode {
        didSet { defaults.set(contrastMode.rawValue, forKey: "contrastMode") }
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
            "refreshInterval": 2.0,
            "pauseInLowPowerMode": true,
            "pauseOnBatteryPower": false,
            "liquidGlass": false,
            "hideDockIcon": false
        ])
        let legacyMode: ContrastMode = (defaults.object(forKey: "adaptiveContrast") as? Bool ?? true) ? .adaptive : .light
        contrastMode = defaults.string(forKey: "contrastMode").flatMap(ContrastMode.init(rawValue:)) ?? legacyMode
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
    private let contrastState: () -> ContrastState
    private let requestCapturePermission: () -> Void
    private let openWeatherLocation: () -> Void
    private var loginError: String?
    private var contrastStatusItem: NSMenuItem?
    private var blockerItems: [ContrastState.Blocker: NSMenuItem] = [:]
    private var permissionItem: NSMenuItem?

    init(
        settings: WidgetSettings,
        settingsChanged: @escaping () -> Void,
        contrastState: @escaping () -> ContrastState,
        openWeatherLocation: @escaping () -> Void,
        requestCapturePermission: @escaping () -> Void
    ) {
        self.settings = settings
        self.settingsChanged = settingsChanged
        self.contrastState = contrastState
        self.openWeatherLocation = openWeatherLocation
        self.requestCapturePermission = requestCapturePermission
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        let image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Widgets")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "Widgets"
        let menu = NSMenu()
        menu.autoenablesItems = false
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
            menu.addItem(statusItem(withTitle: loginError))
        }

        menu.addItem(.separator())
        let state = contrastState()
        let contrastMenu = NSMenu(title: "Contrast")
        for mode in ContrastMode.allCases {
            let option = item(mode.rawValue.capitalized, action: #selector(selectContrast(_:)))
            option.representedObject = mode.rawValue
            option.state = state.mode == mode ? .on : .off
            contrastMenu.addItem(option)
        }
        let contrastTitle = "Contrast (\(state.mode.rawValue.capitalized))"
        let contrastItem = NSMenuItem(title: contrastTitle, action: nil, keyEquivalent: "")
        contrastItem.submenu = contrastMenu
        contrastItem.isEnabled = !state.usesGlass
        menu.addItem(contrastItem)

        let summary = statusItem(withTitle: "")
        contrastStatusItem = summary
        menu.addItem(summary)
        for blocker in ContrastState.Blocker.allCases {
            let item = statusItem(withTitle: blocker.title)
            item.indentationLevel = 1
            blockerItems[blocker] = item
            menu.addItem(item)
        }

        let permission = item("Allow Screen Recording…", action: #selector(allowCapture))
        permissionItem = permission
        menu.addItem(permission)
        refreshContrastStatus()

        let intervalTitle = "Adaptive Contrast Interval"
        let intervalMenu = NSMenu(title: intervalTitle)
        for interval in WidgetSettings.refreshIntervals {
            let option = item("\(interval.formatted()) s", action: #selector(selectInterval(_:)))
            option.representedObject = interval
            option.state = settings.refreshInterval == interval ? .on : .off
            intervalMenu.addItem(option)
        }
        let intervalItem = NSMenuItem(title: intervalTitle, action: nil, keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        intervalItem.isEnabled = state.canConfigureAdaptiveContrast
        menu.addItem(intervalItem)

        let pauseInLowPowerMode = item("Pause in Low Power Mode", toggle: \.pauseInLowPowerMode)
        pauseInLowPowerMode.isEnabled = state.canConfigureAdaptiveContrast
        menu.addItem(pauseInLowPowerMode)

        let pauseOnBatteryPower = item("Pause on Battery Power", toggle: \.pauseOnBatteryPower)
        pauseOnBatteryPower.isEnabled = state.canConfigureAdaptiveContrast
        menu.addItem(pauseOnBatteryPower)

        menu.addItem(.separator())
        menu.addItem(item("Liquid Glass Background", toggle: \.liquidGlass))
        menu.addItem(item("Hide Dock Icon", toggle: \.hideDockIcon))
        menu.addItem(item("Weather Location…", action: #selector(changeWeatherLocation)))
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Widgets", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApplication.shared
        menu.addItem(quit)
    }

    func refreshContrastStatus() {
        let state = contrastState()
        contrastStatusItem?.title = state.statusTitle ?? ""
        contrastStatusItem?.isHidden = state.statusTitle == nil
        for (blocker, item) in blockerItems {
            item.isHidden = !state.blockers.contains(blocker)
        }
        permissionItem?.isHidden = !state.canRequestScreenRecording
    }

    private func statusItem(withTitle title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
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
        guard sender.isEnabled,
              let keyPath = sender.representedObject as? ReferenceWritableKeyPath<WidgetSettings, Bool>
        else { return }
        settings[keyPath: keyPath].toggle()
        settingsChanged()
    }

    @objc private func selectContrast(_ sender: NSMenuItem) {
        guard !contrastState().usesGlass,
              let value = sender.representedObject as? String,
              let mode = ContrastMode(rawValue: value)
        else { return }
        settings.contrastMode = mode
        settingsChanged()
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        guard contrastState().canConfigureAdaptiveContrast,
              let interval = sender.representedObject as? Double,
              WidgetSettings.refreshIntervals.contains(interval)
        else { return }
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

    @objc private func changeWeatherLocation() {
        openWeatherLocation()
    }

    @objc private func allowCapture() {
        requestCapturePermission()
    }
}
