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
    private var widgetWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureApplicationMenu()

        let hostingView = NSHostingView(rootView: ContentView())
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
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone]
        widgetWindow = window

        positionWidgetWindow()
        window.orderFrontRegardless()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        positionWidgetWindow()
    }

    private func positionWidgetWindow() {
        guard let window = widgetWindow, let screen = NSScreen.screens.first else { return }
        let visibleFrame = screen.visibleFrame
        window.setFrameOrigin(NSPoint(
            x: visibleFrame.maxX - window.frame.width - desktopInset,
            y: visibleFrame.maxY - window.frame.height - desktopInset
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
