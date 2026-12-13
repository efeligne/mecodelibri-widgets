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
    private let contrast = WallpaperContrast()
    private let settings = WidgetSettings()
    private var widgetMenu: WidgetMenu?
    private var activeInterval: Double?
    private var lowPowerObserver: NSObjectProtocol?
    private var powerSourceObserver: CFRunLoopSource?
    private var monitorTask: Task<Void, Never>?
    private var contrastTask: Task<Void, Never>?
    private var leftWindow: NSWindow?
    private var rightWindow: NSWindow?
    private var nowPlayingWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureApplicationMenu()
        widgetMenu = WidgetMenu(
            settings: settings,
            settingsChanged: { [weak self] in self?.applySettings() },
            contrastStatus: { [weak self] in self?.contrastStatus() ?? (nil, false) },
            requestCapturePermission: { [weak self] in
                _ = CGRequestScreenCaptureAccess()
                self?.updateContrastCapture()
            }
        )
        applyDockPolicy()

        let leftWindow = makeWidgetWindow(for: .left)
        let rightWindow = makeWidgetWindow(for: .right)
        self.leftWindow = leftWindow
        self.rightWindow = rightWindow
        let nowPlayingWindow = makeDesktopWindow(
            for: NowPlayingView(contrast: contrast, settings: settings)
        )
        self.nowPlayingWindow = nowPlayingWindow

        positionWidgetWindows()
        leftWindow.orderFrontRegardless()
        rightWindow.orderFrontRegardless()
        nowPlayingWindow.orderFrontRegardless()

        monitorTask = Task { [monitor] in
            await monitor.run()
        }
        observePowerChanges()
        updateContrastCapture()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitorTask?.cancel()
        contrastTask?.cancel()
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
            }
        }

        let context = Unmanaged.passUnretained(self).toOpaque()
        powerSourceObserver = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            // The source is scheduled on the main run loop for the lifetime of the delegate.
            MainActor.assumeIsolated {
                let delegate = Unmanaged<WidgetsAppDelegate>.fromOpaque(context).takeUnretainedValue()
                delegate.updateContrastCapture()
            }
        }, context)?.takeRetainedValue()

        if let powerSourceObserver {
            CFRunLoopAddSource(CFRunLoopGetMain(), powerSourceObserver, .commonModes)
        }
    }

    private var isOnBatteryPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        let powerSource = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        return powerSource as String? == kIOPSBatteryPowerValue
    }

    private func contrastStatus() -> (message: String?, needsPermission: Bool) {
        guard settings.adaptiveContrast else { return (nil, false) }
        if settings.liquidGlass {
            return ("Paused: Liquid Glass", false)
        }
        let lowPower = settings.pauseInLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled
        let battery = settings.pauseOnBatteryPower && isOnBatteryPower
        switch (lowPower, battery) {
        case (true, true): return ("Paused: Low Power Mode and battery power", false)
        case (true, false): return ("Paused: Low Power Mode", false)
        case (false, true): return ("Paused: Battery power", false)
        case (false, false):
            return CGPreflightScreenCaptureAccess() ? (nil, false) : ("Screen recording permission needed", true)
        }
    }

    private func updateContrastCapture() {
        guard let leftWindow, let rightWindow, let nowPlayingWindow else { return }
        let interval = settings.adaptiveContrast && contrastStatus().message == nil ? settings.refreshInterval : nil
        guard interval != activeInterval else { return }
        activeInterval = interval

        let previousTask = contrastTask
        previousTask?.cancel()

        guard let interval else {
            contrast.resetColors()
            return
        }

        contrastTask = Task { [contrast] in
            // Wait for any in-flight screenshot before restarting at the new interval.
            await previousTask?.value
            guard !Task.isCancelled else { return }
            await contrast.run(
                leftWindow: leftWindow,
                rightWindow: rightWindow,
                nowPlayingWindow: nowPlayingWindow,
                interval: .seconds(interval)
            )
        }
    }

    private func makeWidgetWindow(for column: ContentView.Column) -> NSWindow {
        makeDesktopWindow(for: ContentView(monitor: monitor, column: column, contrast: contrast, settings: settings))
    }

    private func makeDesktopWindow(for content: some View) -> NSWindow {
        let hostingView = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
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

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        positionWidgetWindows()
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
