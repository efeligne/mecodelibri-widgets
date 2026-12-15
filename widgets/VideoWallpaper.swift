import AppKit
import AVFoundation
import CoreImage
import UniformTypeIdentifiers

@MainActor
final class VideoWallpaper {
    private let defaults: UserDefaults
    private let menuBarWallpaper: MenuBarWallpaper
    private let enabledKey = "videoWallpaperEnabled"
    private let fileKey = "videoWallpaperFile"
    private var videoWindow: NSWindow?
    private var videoView: VideoWallpaperView?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var looperObserver: NSKeyValueObservation?
    private var currentItemObserver: NSKeyValueObservation?
    private weak var frameOutputItem: AVPlayerItem?
    private let frameOutput = AVPlayerItemVideoOutput(
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    private var frameGenerator: AVAssetImageGenerator?
    private var panel: NSOpenPanel?
    private var loadTask: Task<Void, Never>?
    private var firstFrameObserver: NSKeyValueObservation?
    private var displaySleeping = false
    private var onBatteryPower = false
    private var lowPowerMode = false
    private lazy var frameContext = CIContext()
    private var videoTransform = CGAffineTransform.identity
    private var lastContrastFrame: (displaySize: CGSize, image: CGImage)?

    var onVisibilityChange: (() -> Void)?
    private(set) var hasVisibleVideo = false

    private(set) var isEnabled: Bool
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    var pauseInLowPowerMode: Bool {
        get { defaults.object(forKey: "videoWallpaperPauseInLowPowerMode") as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: "videoWallpaperPauseInLowPowerMode")
            updatePlayback()
        }
    }

    var pauseOnBatteryPower: Bool {
        get { defaults.object(forKey: "videoWallpaperPauseOnBatteryPower") as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: "videoWallpaperPauseOnBatteryPower")
            updatePlayback()
        }
    }

    private var pausedByLowPowerMode: Bool { lowPowerMode && pauseInLowPowerMode }
    private var pausedByBatteryPower: Bool { onBatteryPower && pauseOnBatteryPower }

    var matchesMenuBarToVideo: Bool {
        get { defaults.bool(forKey: "videoWallpaperMatchesMenuBar") }
        set {
            defaults.set(newValue, forKey: "videoWallpaperMatchesMenuBar")
            refreshMenuBarWallpaper()
        }
    }

    var menuBarWallpaperError: String? { menuBarWallpaper.errorMessage }

    var statusMessage: String? {
        if isLoading { return "Opening video…" }
        if let errorMessage { return errorMessage }
        guard isEnabled, player != nil else { return nil }

        var reasons: [String] = []
        if pausedByLowPowerMode { reasons.append("Low Power Mode") }
        if pausedByBatteryPower { reasons.append("Battery power") }
        if displaySleeping { reasons.append("Display asleep") }
        if reasons.isEmpty { return nil }
        return "Video wallpaper paused: " + reasons.joined(separator: " · ")
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        menuBarWallpaper = MenuBarWallpaper(defaults: defaults)
        isEnabled = defaults.bool(forKey: enabledKey)
    }

    func restore() {
        refreshMenuBarWallpaper()
        guard isEnabled else { return }
        guard let file = savedFile else {
            setEnabled(false)
            errorMessage = "Choose a video to restore the wallpaper"
            return
        }
        load(file)
    }

    func toggle() {
        if isEnabled {
            setEnabled(false)
            loadTask?.cancel()
            isLoading = false
            removePlayback()
        } else if let file = savedFile, FileManager.default.isReadableFile(atPath: file.path) {
            setEnabled(true)
            load(file)
        } else {
            chooseVideo()
        }
    }

    func chooseVideo() {
        guard !isLoading else { return }
        if let panel {
            NSApplication.shared.activate()
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let picker = NSOpenPanel()
        picker.title = "Choose Video"
        picker.allowedContentTypes = [.movie]
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.level = .floating
        panel = picker

        // Let the status menu finish closing before requesting keyboard focus.
        Task { @MainActor [weak self, weak picker] in
            guard let picker, self?.panel === picker else { return }
            NSApplication.shared.activate()
            picker.makeKeyAndOrderFront(nil)
        }
        picker.begin { [weak self, weak picker] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                let source = picker?.url
                self.panel = nil
                guard result == .OK, let source else { return }
                self.load(source, importing: true)
            }
        }
    }

    func updatePower(onBatteryPower: Bool, lowPowerMode: Bool) {
        self.onBatteryPower = onBatteryPower
        self.lowPowerMode = lowPowerMode
        updatePlayback()
    }

    func setDisplaySleeping(_ sleeping: Bool) {
        displaySleeping = sleeping
        updatePlayback()
    }

    func updateDisplay() {
        guard let videoWindow else { return }
        guard let screen = NSScreen.screens.first else {
            setVideoVisible(false)
            player?.pause()
            return
        }
        videoWindow.setFrame(screen.frame, display: true)
        updatePlayback()
        refreshMenuBarWallpaper()
    }

    func stop() {
        panel?.close()
        loadTask?.cancel()
        removePlayback()
        refreshMenuBarWallpaper()
    }

    func refreshMenuBarWallpaper() {
        let video = hasVisibleVideo && matchesMenuBarToVideo ? savedFile : nil
        let screen = NSScreen.screens.first
        let displaySize = screen?.frame.size
        menuBarWallpaper.update(video: video, screen: screen) { [weak self] in
            guard let displaySize else { return nil }
            return self?.frameForContrast(displaySize: displaySize)
        }
    }

    private var savedFile: URL? {
        guard let filename = defaults.string(forKey: fileKey),
              !filename.isEmpty, filename == (filename as NSString).lastPathComponent,
              let directory = try? Self.videoDirectory()
        else { return nil }

        return directory.appendingPathComponent(filename)
    }

    private func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: enabledKey)
    }

    private func load(_ source: URL, importing: Bool = false) {
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil

        loadTask = Task { [weak self] in
            var importedFile: URL?
            do {
                let file: URL
                if importing {
                    let copy = try await Task.detached(priority: .utility) {
                        try Self.importVideo(from: source)
                    }.value
                    importedFile = copy
                    file = copy
                } else {
                    file = source
                }

                try Task.checkCancellation()
                let asset = AVURLAsset(url: file)
                let (playable, duration) = try await asset.load(.isPlayable, .duration)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                guard playable, duration.seconds.isFinite, duration.seconds > 0, let track = tracks.first else {
                    throw CocoaError(.fileReadCorruptFile)
                }

                let transform = (try? await track.load(.preferredTransform)) ?? .identity
                try Task.checkCancellation()
                guard let self else { throw CancellationError() }
                setUpPlayback(asset, transform: transform)
                if importing {
                    let previousFile = savedFile
                    defaults.set(file.lastPathComponent, forKey: fileKey)
                    if let previousFile, previousFile != file {
                        try? FileManager.default.removeItem(at: previousFile)
                    }
                }
                setEnabled(true)
                isLoading = false
                updateDisplay()
            } catch {
                if let importedFile { try? FileManager.default.removeItem(at: importedFile) }
                guard let self, !Task.isCancelled else { return }
                isLoading = false
                if player == nil { setEnabled(false) }
                errorMessage = "Couldn’t open the video wallpaper"
            }
        }
    }

    private nonisolated static func videoDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        .appendingPathComponent("Video Wallpaper", isDirectory: true)
    }

    private nonisolated static func importVideo(from source: URL) throws -> URL {
        defer { source.stopAccessingSecurityScopedResource() }
        let directory = try videoDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(source.pathExtension)
        do {
            try FileManager.default.copyItem(at: source, to: file)
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    private func setUpPlayback(_ asset: AVAsset, transform: CGAffineTransform) {
        removePlayback()
        videoTransform = transform

        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        self.looper = looper
        self.player = player
        attachFrameOutput(to: player.currentItem)
        currentItemObserver = player.observe(\.currentItem, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor [weak self, weak observed] in
                guard let self, let observed, self.player === observed else { return }
                self.attachFrameOutput(to: observed.currentItem)
            }
        }
        looperObserver = looper.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            Task { @MainActor [weak self, weak observed] in
                guard let self, let observed, self.looper === observed else { return }
                self.removePlayback()
                self.setEnabled(false)
                self.errorMessage = "Couldn’t play the video wallpaper"
            }
        }

        let window = NSWindow(
            contentRect: NSScreen.screens.first?.frame ?? .zero,
            styleMask: .borderless,
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isMovable = false
        window.hasShadow = false
        window.backgroundColor = .black
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone, .ignoresCycle]

        let view = VideoWallpaperView(player: player)
        window.contentView = view
        videoView = view
        videoWindow = window
        firstFrameObserver = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let layerID = ObjectIdentifier(layer)
            Task { @MainActor [weak self] in
                guard let self, let currentLayer = self.videoView?.playerLayer,
                      ObjectIdentifier(currentLayer) == layerID, currentLayer.isReadyForDisplay else { return }
                self.firstFrameObserver = nil
                self.updatePlayback()
            }
        }
    }

    private func updatePlayback() {
        guard let player, videoWindow != nil else { return }
        guard isEnabled, NSScreen.screens.first != nil, !displaySleeping else {
            player.pause()
            return
        }

        // A paused player can display its first frame without starting playback.
        if videoView?.playerLayer.isReadyForDisplay == true {
            setVideoVisible(true)
        }
        if pausedByBatteryPower || pausedByLowPowerMode {
            player.pause()
        } else {
            player.play()
        }
    }

    private func setVideoVisible(_ visible: Bool) {
        guard hasVisibleVideo != visible else { return }
        hasVisibleVideo = visible
        if visible {
            videoWindow?.orderFrontRegardless()
        } else {
            videoWindow?.orderOut(nil)
        }
        refreshMenuBarWallpaper()
        onVisibilityChange?()
    }

    func frameForContrast(displaySize: CGSize) -> CGImage? {
        guard hasVisibleVideo, let player else { return nil }

        return readPlaybackFrame(from: player, displaySize: displaySize) ?? cachedContrastFrame(for: displaySize)
    }

    func sampleFrameForContrast(displaySize: CGSize) async -> CGImage? {
        guard hasVisibleVideo, let player else { return nil }
        if let frame = readPlaybackFrame(from: player, displaySize: displaySize) { return frame }
        if player.rate == 0, let cached = cachedContrastFrame(for: displaySize) { return cached }

        guard let item = player.currentItem else { return cachedContrastFrame(for: displaySize) }
        let generator: AVAssetImageGenerator
        if let frameGenerator {
            generator = frameGenerator
        } else {
            generator = AVAssetImageGenerator(asset: item.asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
            frameGenerator = generator
        }

        let result = try? await generator.image(at: item.currentTime())
        guard !Task.isCancelled, self.player === player, hasVisibleVideo else { return nil }
        if let result, let frame = resizeContrastFrame(result.image, displaySize: displaySize) {
            lastContrastFrame = (displaySize, frame)
            return frame
        }
        return cachedContrastFrame(for: displaySize)
    }

    private func attachFrameOutput(to item: AVPlayerItem?) {
        guard item !== frameOutputItem else { return }
        // AVPlayerLooper plays replicas, so follow the current item instead of the template.
        frameOutputItem?.remove(frameOutput)
        item?.add(frameOutput)
        frameOutputItem = item
    }

    private func readPlaybackFrame(from player: AVQueuePlayer, displaySize: CGSize) -> CGImage? {
        let image: CGImage?
        if player.rate == 0, let buffer = videoView?.playerLayer.displayedReadOnlyPixelBuffer() {
            image = buffer.withUnsafeBuffer { renderContrastFrame($0, displaySize: displaySize) }
        } else if let item = player.currentItem {
            attachFrameOutput(to: item)
            let time = frameOutput.itemTime(forHostTime: CACurrentMediaTime())
            let buffer = frameOutput.pixelBufferAndDisplayTime(forItemTime: time.isValid ? time : item.currentTime()).pixelBuffer
            image = buffer?.withUnsafeBuffer { renderContrastFrame($0, displaySize: displaySize) }
        } else {
            image = nil
        }

        if let image { lastContrastFrame = (displaySize, image) }
        return image
    }

    private func cachedContrastFrame(for displaySize: CGSize) -> CGImage? {
        guard let lastContrastFrame, lastContrastFrame.displaySize == displaySize else { return nil }
        return lastContrastFrame.image
    }

    private func resizeContrastFrame(_ image: CGImage, displaySize: CGSize) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let crop = contrastCrop(bounds: bounds, displaySize: displaySize),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = makeContrastContext(output: crop.output, colorSpace: colorSpace)
        else { return nil }

        context.scaleBy(x: crop.output.width / crop.source.width, y: crop.output.height / crop.source.height)
        context.translateBy(x: -crop.source.minX, y: -crop.source.minY)
        context.draw(image, in: bounds)
        return context.makeImage()
    }

    private func renderContrastFrame(_ buffer: CVPixelBuffer, displaySize: CGSize) -> CGImage? {
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: videoTransform)
        let bounds = image.extent
        guard let (source, output) = contrastCrop(bounds: bounds, displaySize: displaySize),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }

        let scaled = image.cropped(to: source)
            .transformed(by: CGAffineTransform(translationX: -source.minX, y: -source.minY))
            .transformed(by: CGAffineTransform(scaleX: output.width / source.width, y: output.height / source.height))
        if let frame = frameContext.createCGImage(scaled, from: output, format: .RGBA8, colorSpace: colorSpace) {
            return frame
        }
        return renderBGRABuffer(buffer, source: source, output: output, colorSpace: colorSpace)
    }

    private func contrastCrop(bounds: CGRect, displaySize: CGSize) -> (source: CGRect, output: CGRect)? {
        guard bounds.width > 0, bounds.height > 0, displaySize.width > 0, displaySize.height > 0 else { return nil }
        // Match the player's aspect-fill crop for both decoded video sources.
        let fill = max(displaySize.width / bounds.width, displaySize.height / bounds.height)
        let width = displaySize.width / fill
        let height = displaySize.height / fill
        let source = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        let output = CGRect(x: 0, y: 0, width: 960, height: max(1, (960 * displaySize.height / displaySize.width).rounded()))
        return (source, output)
    }

    private func makeContrastContext(output: CGRect, colorSpace: CGColorSpace) -> CGContext? {
        CGContext(
            data: nil, width: Int(output.width), height: Int(output.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        )
    }

    private func renderBGRABuffer(
        _ buffer: CVPixelBuffer,
        source: CGRect,
        output: CGRect,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let data = CVPixelBufferGetBaseAddress(buffer),
              let input = CGContext(
                  data: data, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace, bitmapInfo: format
              )?.makeImage(),
              let context = makeContrastContext(output: output, colorSpace: colorSpace)
        else { return nil }

        context.scaleBy(x: output.width / source.width, y: output.height / source.height)
        context.translateBy(x: -source.minX, y: -source.minY)
        context.concatenate(videoTransform)
        context.draw(input, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func removePlayback() {
        setVideoVisible(false)
        firstFrameObserver = nil
        player?.pause()
        videoView?.playerLayer.player = nil
        looperObserver?.invalidate()
        looperObserver = nil
        looper?.disableLooping()
        currentItemObserver?.invalidate()
        currentItemObserver = nil
        attachFrameOutput(to: nil)
        frameGenerator?.cancelAllCGImageGeneration()
        frameGenerator = nil
        player?.removeAllItems()
        videoWindow?.close()
        videoWindow = nil
        videoView = nil
        looper = nil
        player = nil

        lastContrastFrame = nil
    }
}

private final class VideoWallpaperView: NSView {
    let playerLayer: AVPlayerLayer

    init(player: AVPlayer) {
        playerLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("VideoWallpaperView requires an AVPlayer")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}
