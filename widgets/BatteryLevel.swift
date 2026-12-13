import IOKit.ps

struct BatteryLevel: Equatable {
    let percent: Double
    let isConnectedToPower: Bool
    let isCharging: Bool

    static func read() -> BatteryLevel? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() else {
            return nil
        }

        for index in 0..<CFArrayGetCount(sources) {
            guard let pointer = CFArrayGetValueAtIndex(sources, index) else { continue }
            let source = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            guard let description = IOPSGetPowerSourceDescription(info, source)?
                .takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int,
                  current >= 0, maximum > 0 else {
                continue
            }
            let isCharging = description[kIOPSIsChargingKey] as? Bool == true
            let powerSource = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
            let sourceState = description[kIOPSPowerSourceStateKey] as? String ?? (powerSource as String?)
            return BatteryLevel(
                percent: min(Double(current) / Double(maximum), 1) * 100,
                isConnectedToPower: isCharging || sourceState == kIOPSACPowerValue,
                isCharging: isCharging
            )
        }
        return nil
    }
}
