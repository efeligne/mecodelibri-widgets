import Foundation

enum NowPlayingStatus: Equatable, Sendable {
    case idle
    case unavailable
    case track(title: String, details: String?, playing: Bool)

    var title: String {
        switch self {
        case .idle: "Nothing playing"
        case .unavailable: "Now Playing unavailable"
        case .track(let title, _, _): title
        }
    }

    var details: String? {
        switch self {
        case .track(_, let details, _): details
        default: nil
        }
    }

    var isPlaying: Bool {
        guard case .track(_, _, let playing) = self else { return false }
        return playing
    }
}

nonisolated enum NowPlayingSource {
    private struct Track: Decodable {
        let title: String?
        let artist: String?
        let album: String?
        let playbackRate: Double?
    }

    // The system script host reads the MediaRemote snapshot without an installed helper.
    private static let snapshotScript = #"""
        ObjC.import('Foundation');

        function run() {
            const framework = $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework');
            if (!framework.load) throw Error('MediaRemote could not be loaded');

            const request = $.NSClassFromString('MRNowPlayingRequest');
            if (request.isNil()) throw Error('Now Playing is unavailable');

            const item = request.localNowPlayingItem;
            if (item.isNil()) return 'null';
            const info = item.nowPlayingInfo;
            if (info.isNil()) return 'null';

            function value(field) {
                const entry = info.objectForKey('kMRMediaRemoteNowPlayingInfo' + field);
                return entry.isNil() ? null : ObjC.unwrap(entry);
            }

            return JSON.stringify({
                title: value('Title'),
                artist: value('Artist'),
                album: value('Album'),
                playbackRate: value('PlaybackRate')
            });
        }
        """#

    static func read() -> NowPlayingStatus {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", snapshotScript]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let timeout = DispatchWorkItem {
                if process.isRunning { process.terminate() }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5, execute: timeout)
            defer { timeout.cancel() }

            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return .unavailable }

            guard let track = try JSONDecoder().decode(Track?.self, from: data),
                  let title = nonempty(track.title)
            else { return .idle }
            let details = [nonempty(track.artist), nonempty(track.album)].compactMap { $0 }
            return .track(
                title: title,
                details: details.isEmpty ? nil : details.joined(separator: " · "),
                playing: (track.playbackRate ?? 0) > 0
            )
        } catch {
            return .unavailable
        }
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
