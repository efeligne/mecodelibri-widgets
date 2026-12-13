import CoreWLAN

struct WiFiSignal {
    static func read() -> Double? {
        guard let rssi = CWWiFiClient.shared().interface()?.rssiValue(), rssi < 0 else {
            return nil
        }
        let fraction = (Double(rssi) + 90) / 60
        return min(max(fraction, 0), 1) * 100
    }
}
