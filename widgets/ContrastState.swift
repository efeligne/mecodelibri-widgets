enum ContrastMode: String, CaseIterable {
    case dark
    case light
    case adaptive
}

enum MetricInk: Equatable {
    case light
    case dark

    var isDark: Bool { self == .dark }
}

struct ContrastState: Equatable {
    enum Blocker: CaseIterable {
        case liquidGlass
        case lowPowerMode
        case batteryPower
        case screenRecordingPermission

        var title: String {
            switch self {
            case .liquidGlass: "Liquid Glass uses system contrast"
            case .lowPowerMode: "Low Power Mode is on"
            case .batteryPower: "Running on battery power"
            case .screenRecordingPermission: "Screen recording permission needed"
            }
        }
    }

    enum CapturePhase {
        case sampling
        case active
        case waitingForWallpaper
    }

    let mode: ContrastMode
    let usesGlass: Bool
    let usesVideoWallpaper: Bool
    let hasScreenRecordingPermission: Bool
    let blockers: [Blocker]
    var capturePhase: CapturePhase

    init(
        mode: ContrastMode,
        usesGlass: Bool,
        usesVideoWallpaper: Bool = false,
        pausedByLowPowerMode: Bool = false,
        pausedByBatteryPower: Bool = false,
        hasScreenRecordingPermission: Bool = false,
        capturePhase: CapturePhase = .sampling
    ) {
        self.mode = mode
        self.usesGlass = usesGlass
        self.usesVideoWallpaper = usesVideoWallpaper
        self.hasScreenRecordingPermission = hasScreenRecordingPermission
        self.capturePhase = capturePhase

        var blockers: [Blocker] = []
        if mode == .adaptive {
            if usesGlass { blockers.append(.liquidGlass) }
            if pausedByLowPowerMode { blockers.append(.lowPowerMode) }
            if pausedByBatteryPower { blockers.append(.batteryPower) }
            if !usesVideoWallpaper && !hasScreenRecordingPermission { blockers.append(.screenRecordingPermission) }
        }
        self.blockers = blockers
    }

    var canConfigureAdaptiveContrast: Bool { mode == .adaptive && !usesGlass }
    var shouldCapture: Bool { mode == .adaptive && blockers.isEmpty }
    var canRequestScreenRecording: Bool { canConfigureAdaptiveContrast && !hasScreenRecordingPermission }

    var fixedInk: MetricInk? {
        guard !usesGlass else { return nil }
        switch mode {
        case .dark: return .dark
        case .light: return .light
        case .adaptive: return nil
        }
    }

    var statusTitle: String? {
        if !blockers.isEmpty { return "Adaptive contrast paused" }
        if usesGlass { return "Liquid Glass uses system contrast" }
        guard shouldCapture else { return nil }

        switch capturePhase {
        case .sampling: return "Adaptive contrast sampling wallpaper…"
        case .waitingForWallpaper: return "Adaptive contrast waiting for wallpaper…"
        case .active: return nil
        }
    }
}
