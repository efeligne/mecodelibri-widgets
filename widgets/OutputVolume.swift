import AudioToolbox
import CoreAudio

struct OutputVolume {
    static func read() -> Double? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        guard readAudioProperty(
            AudioObjectID(kAudioObjectSystemObject),
            kAudioHardwarePropertyDefaultOutputDevice,
            scope: kAudioObjectPropertyScopeGlobal,
            into: &device
        ), device != kAudioObjectUnknown else {
            return nil
        }

        let mainMute = isMuted(device)
        if mainMute == true { return 0 }

        let channels = (0..<outputChannelCount(device)).map { UInt32($0 + 1) }
        if mainMute == nil, !channels.isEmpty, channels.allSatisfy({ isMuted(device, element: $0) == true }) {
            return 0
        }

        var volume: Float32 = 0
        if readAudioProperty(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, into: &volume)
            || readAudioProperty(device, kAudioDevicePropertyVolumeScalar, into: &volume) {
            return percent(Double(volume))
        }

        let volumes = channels.compactMap { channel -> Double? in
            if isMuted(device, element: channel) == true { return 0 }
            var volume: Float32 = 0
            guard readAudioProperty(device, kAudioDevicePropertyVolumeScalar, element: channel, into: &volume),
                  volume.isFinite else {
                return nil
            }
            return Double(volume)
        }
        guard !volumes.isEmpty else { return nil }
        return percent(volumes.reduce(0, +) / Double(volumes.count))
    }

    private static func isMuted(
        _ device: AudioDeviceID,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> Bool? {
        var muted: UInt32 = 0
        guard readAudioProperty(device, kAudioDevicePropertyMute, element: element, into: &muted) else {
            return nil
        }
        return muted != 0
    }

    private static func percent(_ fraction: Double) -> Double? {
        guard fraction.isFinite else { return nil }
        return min(max(fraction, 0), 1) * 100
    }

    private static func readAudioProperty<Value>(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        into value: inout Value
    ) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        let expectedSize = UInt32(MemoryLayout<Value>.size)
        var size = expectedSize
        let status = withUnsafeMutableBytes(of: &value) { buffer in
            guard let baseAddress = buffer.baseAddress else { return kAudioHardwareBadPropertySizeError }
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, baseAddress)
        }
        return status == noErr && size == expectedSize
    }

    private static func outputChannelCount(_ device: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else {
            return 0
        }

        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, storage) == noErr else {
            return 0
        }

        let buffers = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
