import AppKit
import CoreGraphics
import Observation
import ScreenCaptureKit

enum MetricInk: Equatable {
    case light
    case dark

    var isDark: Bool { self == .dark }
}

struct MetricRowInk: Equatable {
    var icon: MetricInk = .light
    var value: MetricInk = .light
    var bar: MetricInk = .light
}

@MainActor
@Observable
final class WallpaperContrast {
    private(set) var leftRows = Array(repeating: MetricRowInk(), count: MetricLayout.rowCount)
    private(set) var rightRows = Array(repeating: MetricRowInk(), count: MetricLayout.rowCount)

    private(set) var nowPlayingInk: MetricInk = .light

    @ObservationIgnored private var pendingNowPlayingInk: MetricInk?
    @ObservationIgnored private var pendingLeftRows: [MetricRowInk]?
    @ObservationIgnored private var pendingRightRows: [MetricRowInk]?

    func resetColors() {
        leftRows = Array(repeating: MetricRowInk(), count: MetricLayout.rowCount)
        rightRows = Array(repeating: MetricRowInk(), count: MetricLayout.rowCount)
        nowPlayingInk = .light
    }

    func run(leftWindow: NSWindow, rightWindow: NSWindow, nowPlayingWindow: NSWindow, interval: Duration) async {
        resetPendingSamples()

        while !Task.isCancelled {
            do {
                try await refresh(leftWindow: leftWindow, rightWindow: rightWindow, nowPlayingWindow: nowPlayingWindow)
            } catch {
                resetPendingSamples()
            }
            try? await Task.sleep(for: interval)
        }
    }

    private func resetPendingSamples() {
        pendingLeftRows = nil
        pendingRightRows = nil
        pendingNowPlayingInk = nil
    }

    private func refresh(leftWindow: NSWindow, rightWindow: NSWindow, nowPlayingWindow: NSWindow) async throws {
        guard let screen = NSScreen.screens.first,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return }

        let screenFrame = screen.frame
        let leftFrame = leftWindow.frame
        let rightFrame = rightWindow.frame
        let nowPlayingFrame = nowPlayingWindow.frame
        let widgetWindowIDs = [leftWindow.windowNumber, rightWindow.windowNumber, nowPlayingWindow.windowNumber]
        let widgetLevel = leftWindow.level.rawValue
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            resetPendingSamples()
            return
        }

        // Desktop-level widgets can be absent when enumeration excludes desktop windows.
        let excluded = content.windows.filter { window in
            widgetWindowIDs.contains(Int(window.windowID)) || window.windowLayer >= widgetLevel
        }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        filter.includeMenuBar = false

        let configuration = SCStreamConfiguration()
        configuration.width = 960
        configuration.height = max(1, Int(CGFloat(configuration.width) * screenFrame.height / screenFrame.width))
        configuration.showsCursor = false
        configuration.ignoreShadowsDisplay = true
        try Task.checkCancellation()
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()

        guard leftWindow.frame == leftFrame, rightWindow.frame == rightFrame,
              nowPlayingWindow.frame == nowPlayingFrame,
              let currentScreen = NSScreen.screens.first, currentScreen.frame == screenFrame,
              currentScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == displayID
        else {
            resetPendingSamples()
            return
        }

        let leftSample = sampleRows(in: leftFrame, on: screenFrame, image: image, previous: leftRows)
        let rightSample = sampleRows(in: rightFrame, on: screenFrame, image: image, previous: rightRows)
        leftRows = confirmedRows(leftSample, after: pendingLeftRows, keeping: leftRows)
        rightRows = confirmedRows(rightSample, after: pendingRightRows, keeping: rightRows)
        pendingLeftRows = leftSample
        pendingRightRows = rightSample

        let nowPlayingSample = ink(in: nowPlayingFrame, on: screenFrame, image: image, previous: nowPlayingInk)
        if nowPlayingSample == pendingNowPlayingInk {
            nowPlayingInk = nowPlayingSample
        }
        pendingNowPlayingInk = nowPlayingSample
    }

    private func confirmedRows(
        _ sample: [MetricRowInk],
        after previousSample: [MetricRowInk]?,
        keeping displayed: [MetricRowInk]
    ) -> [MetricRowInk] {
        guard let previousSample else { return displayed }
        return displayed.indices.map { index in
            let current = sample[index]
            let previous = previousSample[index]
            let fallback = displayed[index]
            return MetricRowInk(
                icon: current.icon == previous.icon ? current.icon : fallback.icon,
                value: current.value == previous.value ? current.value : fallback.value,
                bar: current.bar == previous.bar ? current.bar : fallback.bar
            )
        }
    }

    private func sampleRows(
        in windowFrame: CGRect,
        on screenFrame: CGRect,
        image: CGImage,
        previous: [MetricRowInk]
    ) -> [MetricRowInk] {
        let rowStride = MetricLayout.rowHeight + MetricLayout.rowSpacing
        let valueWidth = MetricLayout.valueWidth - MetricLayout.trailingInset
        let barWidth = MetricLayout.barWidth - MetricLayout.trailingInset
        let iconX = windowFrame.minX
        let valueX = iconX + MetricLayout.iconWidth
        let barX = valueX + MetricLayout.valueWidth

        return previous.enumerated().map { index, row in
            let centerY = windowFrame.maxY - MetricLayout.rowHeight / 2 - CGFloat(index) * rowStride
            let icon = CGRect(x: iconX + 8, y: centerY - 10, width: MetricLayout.iconWidth - 16, height: 20)
            let value = CGRect(x: valueX, y: centerY - 9, width: valueWidth, height: 18)
            let bar = CGRect(x: barX, y: centerY - 4, width: barWidth, height: 8)

            return MetricRowInk(
                icon: ink(in: icon, on: screenFrame, image: image, previous: row.icon),
                value: ink(in: value, on: screenFrame, image: image, previous: row.value),
                bar: ink(in: bar, on: screenFrame, image: image, previous: row.bar)
            )
        }
    }

    private func ink(in rect: CGRect, on screenFrame: CGRect, image: CGImage, previous: MetricInk) -> MetricInk {
        guard let luminance = luminance(in: rect, on: screenFrame, image: image) else { return previous }

        // Black and white have equal contrast around 0.179. Keep the current ink near that point.
        return luminance > (previous.isDark ? 0.14 : 0.23) ? .dark : .light
    }

    private func luminance(in windowFrame: CGRect, on screenFrame: CGRect, image: CGImage) -> Double? {
        let scaleX = CGFloat(image.width) / screenFrame.width
        let scaleY = CGFloat(image.height) / screenFrame.height
        // AppKit frames start at the bottom left, while captured image rows start at the top.
        let region = CGRect(
            x: (windowFrame.minX - screenFrame.minX) * scaleX,
            y: (screenFrame.maxY - windowFrame.maxY) * scaleY,
            width: windowFrame.width * scaleX,
            height: windowFrame.height * scaleY
        ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))

        let sampleSide = 8
        let pixelCount = sampleSide * sampleSide
        guard !region.isEmpty,
              let crop = image.cropping(to: region),
              let colorSpace = CGColorSpace(name: CGColorSpace.linearSRGB),
              let context = CGContext(
                  data: nil,
                  width: sampleSide,
                  height: sampleSide,
                  bitsPerComponent: 8,
                  bytesPerRow: sampleSide * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
              ),
              let data = context.data
        else { return nil }

        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))

        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var luminance = 0.0
        for pixel in 0..<pixelCount {
            let offset = pixel * 4
            luminance += 0.2126 * Double(pixels[offset])
            luminance += 0.7152 * Double(pixels[offset + 1])
            luminance += 0.0722 * Double(pixels[offset + 2])
        }
        return luminance / (255 * Double(pixelCount))
    }
}
