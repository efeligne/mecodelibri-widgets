import AppKit
import AVFoundation

@MainActor
final class MenuBarWallpaper {
    private struct Request: Equatable {
        let video: URL
        let displayID: String
    }

    private struct Backup: Codable {
        let displayID: String
        let originalURL: URL
        let posterName: String
        let scaling: Int?
        let allowClipping: Bool?
        let fillColor: Data?

        init(displayID: String, originalURL: URL, posterName: String, options: [NSWorkspace.DesktopImageOptionKey: Any]) {
            self.displayID = displayID
            self.originalURL = originalURL
            self.posterName = posterName
            scaling = (options[.imageScaling] as? NSNumber)?.intValue
            allowClipping = (options[.allowClipping] as? NSNumber)?.boolValue
            fillColor = (options[.fillColor] as? NSColor).flatMap {
                try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true)
            }
        }

        var options: [NSWorkspace.DesktopImageOptionKey: Any] {
            var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let scaling { options[.imageScaling] = NSNumber(value: scaling) }
            if let allowClipping { options[.allowClipping] = NSNumber(value: allowClipping) }
            if let fillColor, let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: fillColor) {
                options[.fillColor] = color
            }
            return options
        }
    }

    private let defaults: UserDefaults
    private let backupsKey = "videoWallpaperMenuBarBackups"
    private var backups: [Backup]
    private var request: Request?
    private var posterTask: Task<Void, Never>?

    private(set) var errorMessage: String?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: backupsKey),
           let saved = try? JSONDecoder().decode([Backup].self, from: data) {
            backups = saved
        } else {
            backups = []
        }
    }

    func update(video: URL?, screen: NSScreen?, displayedFrame: @escaping () -> CGImage?) {
        let nextRequest: Request?
        if let video, let screen, let id = displayID(for: screen) {
            nextRequest = Request(video: video, displayID: id)
        } else {
            nextRequest = nil
        }

        if nextRequest != request {
            request = nextRequest
            posterTask?.cancel()
            errorMessage = nil
            if let nextRequest {
                posterTask = Task { [weak self] in
                    do {
                        let image: CGImage
                        do {
                            let asset = AVURLAsset(url: nextRequest.video)
                            let duration = try await asset.load(.duration).seconds
                            let generator = AVAssetImageGenerator(asset: asset)
                            generator.appliesPreferredTrackTransform = true
                            generator.maximumSize = CGSize(width: 3840, height: 3840)
                            let time = CMTime(seconds: min(0.5, duration / 2), preferredTimescale: 600)
                            image = try await generator.image(at: time).image
                        } catch {
                            try Task.checkCancellation()
                            guard let frame = displayedFrame() else { throw error }
                            image = frame
                        }
                        try Task.checkCancellation()
                        guard let self, request == nextRequest else { return }
                        try installPoster(image, for: nextRequest)
                    } catch {
                        guard !Task.isCancelled, self?.request == nextRequest else { return }
                        self?.errorMessage = "Couldn’t match the menu bar wallpaper"
                    }
                }
            }
        }
        restoreWallpapers(except: nextRequest?.displayID)
    }

    private func installPoster(_ image: CGImage, for request: Request) throws {
        let workspace = NSWorkspace.shared
        guard let screen = NSScreen.screens.first(where: { displayID(for: $0) == request.displayID }),
              let original = workspace.desktopImageURL(for: screen)
        else { throw CocoaError(.fileReadNoSuchFile) }

        let posterName = UUID().uuidString
        let poster = try posterURL(named: posterName)
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.createDirectory(at: poster.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: poster, options: .atomic)

        // Record the original before changing the desktop so a relaunch can restore it.
        let originalBackup = backups.first { backup in
            backup.displayID == request.displayID && matchesPoster(original, backup: backup)
        }
        let options = originalBackup?.options ?? workspace.desktopImageOptions(for: screen) ?? [:]
        let backup = Backup(
            displayID: request.displayID,
            originalURL: originalBackup?.originalURL ?? original,
            posterName: posterName,
            options: options
        )
        backups.append(backup)
        saveBackups()
        let posterOptions: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: true
        ]
        do {
            try workspace.setDesktopImageURL(poster, for: screen, options: posterOptions)
        } catch {
            if let current = workspace.desktopImageURL(for: screen), !matchesPoster(current, backup: backup) {
                removeBackup(backup)
            }
            throw error
        }

        // A successful request can be applied after a Space transition. Keep the
        // previous poster's backup unless macOS already reports its replacement.
        if let originalBackup,
           let current = workspace.desktopImageURL(for: screen),
           matchesPoster(current, backup: backup) {
            removeBackup(originalBackup)
        }
    }

    private func restoreWallpapers(except activeDisplayID: String?) {
        let workspace = NSWorkspace.shared
        for screen in NSScreen.screens {
            guard let id = displayID(for: screen), id != activeDisplayID,
                  let current = workspace.desktopImageURL(for: screen),
                  let backup = backups.first(where: {
                      $0.displayID == id && matchesPoster(current, backup: $0)
                  })
            else { continue }

            // Only restore a desktop that still shows a frame installed by this app.
            do {
                try workspace.setDesktopImageURL(backup.originalURL, for: screen, options: backup.options)
                if let restored = workspace.desktopImageURL(for: screen), sameWallpaper(restored, backup.originalURL) {
                    removeBackup(backup)
                }
            } catch {
                errorMessage = "Couldn’t restore the previous desktop wallpaper"
            }
        }
    }

    private func matchesPoster(_ current: URL, backup: Backup) -> Bool {
        guard let poster = try? posterURL(named: backup.posterName) else { return false }
        return sameWallpaper(current, poster)
    }

    private func sameWallpaper(_ first: URL, _ second: URL) -> Bool {
        first.standardizedFileURL.resolvingSymlinksInPath() == second.standardizedFileURL.resolvingSymlinksInPath()
    }

    private func removeBackup(_ backup: Backup) {
        backups.removeAll { $0.posterName == backup.posterName }
        saveBackups()
        if let poster = try? posterURL(named: backup.posterName) {
            try? FileManager.default.removeItem(at: poster)
        }
    }

    private func saveBackups() {
        if let data = try? JSONEncoder().encode(backups) {
            defaults.set(data, forKey: backupsKey)
        }
    }

    private func displayID(for screen: NSScreen) -> String? {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
        else { return nil }

        return CFUUIDCreateString(nil, uuid) as String
    }

    private func posterURL(named name: String) throws -> URL {
        guard UUID(uuidString: name) != nil else { throw CocoaError(.fileReadInvalidFileName) }
        return try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        .appendingPathComponent("Menu Bar Wallpaper", isDirectory: true)
        .appendingPathComponent(name)
        .appendingPathExtension("jpg")
    }
}
