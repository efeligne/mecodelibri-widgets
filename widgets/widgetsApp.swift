//
//  widgetsApp.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import AppKit
import CoreGraphics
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
    private var monitorTask: Task<Void, Never>?
    private var contrastTask: Task<Void, Never>?
    private var leftWindow: NSWindow?
    private var rightWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureApplicationMenu()

        let leftWindow = makeWidgetWindow(for: .left)
        let rightWindow = makeWidgetWindow(for: .right)
        self.leftWindow = leftWindow
        self.rightWindow = rightWindow

        positionWidgetWindows()
        leftWindow.orderFrontRegardless()
        rightWindow.orderFrontRegardless()

        monitorTask = Task { [monitor] in
            await monitor.run()
        }
        contrastTask = Task { [contrast] in
            await contrast.run(leftWindow: leftWindow, rightWindow: rightWindow)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitorTask?.cancel()
        contrastTask?.cancel()
    }

    private func makeWidgetWindow(for column: ContentView.Column) -> NSWindow {
        let hostingView = NSHostingView(
            rootView: ContentView(monitor: monitor, column: column, contrast: contrast)
        )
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
        guard let leftWindow, let rightWindow, let screen = NSScreen.screens.first else { return }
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
