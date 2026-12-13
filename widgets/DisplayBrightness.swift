import CoreGraphics
import Darwin
import IOKit.graphics

struct DisplayBrightness {
    private typealias BrightnessReader = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    private static let readSystemBrightness: BrightnessReader? = {
        guard let library = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            RTLD_LAZY | RTLD_LOCAL
        ) else {
            return nil
        }
        guard let symbol = dlsym(library, "DisplayServicesGetBrightness") else {
            dlclose(library)
            return nil
        }

        // Keep the framework loaded for the lifetime of the cached function.
        return unsafeBitCast(symbol, to: BrightnessReader.self)
    }()

    static func read() -> Double? {
        let display = CGMainDisplayID()
        var systemBrightness: Float = 0
        if let readSystemBrightness, readSystemBrightness(display, &systemBrightness) == 0,
           let brightness = percent(Double(systemBrightness)) {
            return brightness
        }

        let vendor = CGDisplayVendorNumber(display)
        let model = CGDisplayModelNumber(display)
        let serial = CGDisplaySerialNumber(display)
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IODisplayConnect"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var matchedDisplay = false
        var result: Double?
        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            guard let info = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayOnlyPreferredName))?
                .takeRetainedValue() as? [String: Any],
                  info[kDisplayVendorID] as? UInt32 == vendor,
                  info[kDisplayProductID] as? UInt32 == model,
                  serial == 0 || info[kDisplaySerialNumber] as? UInt32 == serial else {
                continue
            }

            // Identical displays without serial numbers cannot be distinguished here.
            guard !matchedDisplay else { return nil }
            matchedDisplay = true
            var brightness: Float = 0
            if IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &brightness)
                == kIOReturnSuccess {
                result = percent(Double(brightness))
            }
        }
        return result
    }

    private static func percent(_ fraction: Double) -> Double? {
        guard fraction.isFinite else { return nil }
        return min(max(fraction, 0), 1) * 100
    }
}
