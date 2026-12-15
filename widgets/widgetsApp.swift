//
//  widgetsApp.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import AppKit
import CoreGraphics
import IOKit.ps
import SwiftUI

@main
struct WidgetsApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = WidgetsAppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}

@MainActor
private final class WidgetsAppDelegate: NSObject, NSApplicationDelegate {
    private let desktopInset: CGFloat = 24
    private let monitor = SystemMonitor()
    private let weather = WeatherModel()
    private let videoWallpaper = VideoWallpaper()
    private let contrast = WallpaperContrast()
    private let settings = WidgetSettings()
    private var widgetMenu: WidgetMenu?
    private var activeInterval: Double?
    private var lowPowerObserver: NSObjectProtocol?
    private var displayObservers: [NSObjectProtocol] = []
    private var powerSourceObserver: CFRunLoopSource?
    private var monitorTask: Task<Void, Never>?
    private var contrastTask: Task<Void, Never>?
    private var leftWindow: NSWindow?
    private var rightWindow: NSWindow?
    private var nowPlayingWindow: NSWindow?
    private var clockWindow: NSWindow?
    private var weatherWindow: NSWindow?
    private var weatherLocationWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureApplicationMenu()
        widgetMenu = WidgetMenu(
            settings: settings,
            videoWallpaper: videoWallpaper,
            settingsChanged: { [weak self] in self?.applySettings() },
            contrastState: { [contrast] in contrast.state },
            openWeatherLocation: { [weak self] in self?.showWeatherLocation() },
            requestCapturePermission: { [weak self] in
                guard let self else { return }
                updateContrastCapture()
                guard contrast.state.canRequestScreenRecording else { return }
                _ = CGRequestScreenCaptureAccess()
                updateContrastCapture()
            }
        )
        applyDockPolicy()

        let leftWindow = makeWidgetWindow(for: .left)
        let rightWindow = makeWidgetWindow(for: .right)
        self.leftWindow = leftWindow
        self.rightWindow = rightWindow
        let nowPlayingWindow = makeDesktopWindow(
            for: NowPlayingView(contrast: contrast)
                .onGeometryChange(for: CGSize.self, of: \.size) { [weak self] size in
                    guard let self else { return }
                    resizeBottomWindow(self.nowPlayingWindow, to: size, alignedToRight: false)
                },
            followsContentSize: true
        )
        self.nowPlayingWindow = nowPlayingWindow
        let clockWindow = makeDesktopWindow(for: DesktopClockView(contrast: contrast, settings: settings))
        self.clockWindow = clockWindow
        let weatherWindow = makeDesktopWindow(
            for: WeatherView(model: weather, contrast: contrast)
                .onGeometryChange(for: CGSize.self, of: \.size) { [weak self] size in
                    guard let self else { return }
                    resizeBottomWindow(self.weatherWindow, to: size, alignedToRight: true)
                },
            followsContentSize: true
        )
        self.weatherWindow = weatherWindow

        positionWidgetWindows()
        updateContrastCapture()
        leftWindow.orderFrontRegardless()
        rightWindow.orderFrontRegardless()
        nowPlayingWindow.orderFrontRegardless()
        clockWindow.orderFrontRegardless()
        weatherWindow.orderFrontRegardless()

        monitorTask = Task { [monitor] in
            await monitor.run()
        }
        videoWallpaper.onVisibilityChange = { [weak self] in self?.updateContrastCapture() }
        observePowerChanges()
        observeDisplaySleep()
        observeWallpaperSpaces()
        updateVideoWallpaperPower()
        videoWallpaper.restore()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitorTask?.cancel()
        contrastTask?.cancel()
        videoWallpaper.onVisibilityChange = nil
        videoWallpaper.stop()
        for observer in displayObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let lowPowerObserver {
            NotificationCenter.default.removeObserver(lowPowerObserver)
        }
        if let powerSourceObserver {
            CFRunLoopSourceInvalidate(powerSourceObserver)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        updateContrastCapture()
    }

    private func applySettings() {
        applyDockPolicy()
        updateContrastCapture()
    }

    private func applyDockPolicy() {
        let application = NSApplication.shared
        let policy: NSApplication.ActivationPolicy = settings.hideDockIcon ? .accessory : .regular
        if application.activationPolicy() != policy, !application.setActivationPolicy(policy) {
            settings.hideDockIcon = application.activationPolicy() == .accessory
        }
    }

    private func observePowerChanges() {
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateContrastCapture()
                self?.updateVideoWallpaperPower()
            }
        }

        let context = Unmanaged.passUnretained(self).toOpaque()
        powerSourceObserver = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            // The source is scheduled on the main run loop for the lifetime of the delegate.
            MainActor.assumeIsolated {
                let delegate = Unmanaged<WidgetsAppDelegate>.fromOpaque(context).takeUnretainedValue()
                delegate.updateContrastCapture()
                delegate.updateVideoWallpaperPower()
            }
        }, context)?.takeRetainedValue()

        if let powerSourceObserver {
            CFRunLoopAddSource(CFRunLoopGetMain(), powerSourceObserver, .commonModes)
        }
    }

    private func observeDisplaySleep() {
        let center = NSWorkspace.shared.notificationCenter
        for (notification, sleeping) in [
            (NSWorkspace.screensDidSleepNotification, true),
            (NSWorkspace.screensDidWakeNotification, false)
        ] {
            let observer = center.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.videoWallpaper.setDisplaySleeping(sleeping)
                }
            }
            displayObservers.append(observer)
        }
    }

    private func observeWallpaperSpaces() {
        let observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.videoWallpaper.refreshMenuBarWallpaper()
            }
        }
        displayObservers.append(observer)
    }

    private func updateVideoWallpaperPower() {
        videoWallpaper.updatePower(
            onBatteryPower: isOnBatteryPower,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }

    private var isOnBatteryPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        let powerSource = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        return powerSource as String? == kIOPSBatteryPowerValue
    }

    private func updateContrastCapture(restart: Bool = false) {
        guard let leftWindow, let rightWindow, let nowPlayingWindow, let clockWindow, let weatherWindow else { return }
        let adaptive = settings.contrastMode == .adaptive
        var state = ContrastState(
            mode: settings.contrastMode,
            usesGlass: settings.liquidGlass,
            usesVideoWallpaper: videoWallpaper.hasVisibleVideo,
            pausedByLowPowerMode: adaptive && settings.pauseInLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled,
            pausedByBatteryPower: adaptive && settings.pauseOnBatteryPower && isOnBatteryPower,
            hasScreenRecordingPermission: adaptive && !settings.liquidGlass && CGPreflightScreenCaptureAccess(),
            capturePhase: contrast.state.capturePhase
        )
        let interval = state.shouldCapture ? settings.refreshInterval : nil
        let sourceChanged = state.usesVideoWallpaper != contrast.state.usesVideoWallpaper
        let needsRestart = interval != activeInterval || (interval != nil && (restart || sourceChanged))
        if needsRestart, interval != nil {
            state.capturePhase = .sampling
        }
        contrast.state = state
        widgetMenu?.refreshContrastStatus()

        guard needsRestart else { return }
        activeInterval = interval
        let previousTask = contrastTask
        previousTask?.cancel()
        guard let interval else { return }

        let videoSource = state.usesVideoWallpaper ? videoWallpaper : nil
        contrastTask = Task { [weak self, contrast] in
            // Wait for any in-flight screenshot before starting the new cycle.
            await previousTask?.value
            guard !Task.isCancelled else { return }
            await contrast.run(
                leftWindow: leftWindow,
                rightWindow: rightWindow,
                nowPlayingWindow: nowPlayingWindow,
                clockWindow: clockWindow,
                weatherWindow: weatherWindow,
                videoWallpaper: videoSource,
                interval: .seconds(interval),
                onPhaseChange: { self?.widgetMenu?.refreshContrastStatus() },
                onPermissionLost: { self?.updateContrastCapture() }
            )
        }
    }

    private func makeWidgetWindow(for column: ContentView.Column) -> NSWindow {
        makeDesktopWindow(for: ContentView(monitor: monitor, column: column, contrast: contrast))
    }

    private func makeDesktopWindow(for content: some View, followsContentSize: Bool = false) -> NSWindow {
        let hostingView = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        if followsContentSize {
            // These windows resize explicitly so their desktop anchor stays fixed.
            hostingView.sizingOptions = []
        }
        window.contentView = hostingView
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = false
        window.isRestorable = false
        // Wallpaper apps can place their windows just below the desktop icons.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone]
        return window
    }

    private func resizeBottomWindow(_ window: NSWindow?, to contentSize: CGSize, alignedToRight: Bool) {
        guard let window, contentSize.width.isFinite, contentSize.height.isFinite,
              contentSize.width > 0, contentSize.height > 0
        else { return }

        let size = CGSize(width: ceil(contentSize.width), height: ceil(contentSize.height))
        let frame = window.frame
        guard frame.size != size else { return }

        window.setFrame(
            CGRect(
                x: alignedToRight ? frame.maxX - size.width : frame.minX,
                y: frame.minY,
                width: size.width,
                height: size.height
            ),
            display: true
        )
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        positionWidgetWindows()
        videoWallpaper.updateDisplay()
        updateContrastCapture(restart: true)
    }

    private func positionWidgetWindows() {
        guard let leftWindow, let rightWindow, let nowPlayingWindow, let screen = NSScreen.screens.first else { return }
        let visibleFrame = screen.visibleFrame
        let top = visibleFrame.maxY - desktopInset

        leftWindow.setFrameOrigin(NSPoint(
            x: visibleFrame.minX + desktopInset,
            y: top - leftWindow.frame.height
        ))
        rightWindow.setFrameOrigin(NSPoint(
            x: visibleFrame.maxX - rightWindow.frame.width - desktopInset,
            y: top - rightWindow.frame.height
        ))
        nowPlayingWindow.setFrameOrigin(NSPoint(
            x: visibleFrame.minX + desktopInset,
            y: visibleFrame.minY + desktopInset
        ))
        if let weatherWindow {
            weatherWindow.setFrameOrigin(NSPoint(
                x: visibleFrame.maxX - weatherWindow.frame.width - desktopInset,
                y: visibleFrame.minY + desktopInset
            ))
        }
        if let clockWindow {
            clockWindow.setFrameOrigin(NSPoint(
                x: visibleFrame.midX - clockWindow.frame.width / 2,
                y: top - clockWindow.frame.height
            ))
        }
    }

    private func showWeatherLocation() {
        if let weatherLocationWindow, weatherLocationWindow.isVisible {
            NSApplication.shared.activate()
            weatherLocationWindow.makeKeyAndOrderFront(nil)
            return
        }

        let picker = WeatherLocationView(
            currentLocation: weather.location,
            onSelect: { [weak self] location in
                self?.weather.select(location)
                self?.weatherLocationWindow?.close()
            },
            onCancel: { [weak self] in self?.weatherLocationWindow?.close() }
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: picker))
        window.title = "Weather Location"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        weatherLocationWindow = window
        window.center()
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func configureApplicationMenu() {
        let applicationName = ProcessInfo.processInfo.processName
        let applicationMenu = NSMenu(title: applicationName)
        applicationMenu.addItem(
            withTitle: "Quit \(applicationName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        let menuBar = NSMenu()
        let applicationItem = NSMenuItem()
        applicationItem.submenu = applicationMenu
        menuBar.addItem(applicationItem)
        NSApplication.shared.mainMenu = menuBar
    }
}
