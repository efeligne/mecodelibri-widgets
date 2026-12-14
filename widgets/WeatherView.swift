import SwiftUI

struct WeatherView: View {
    let model: WeatherModel
    let contrast: WallpaperContrast

    var body: some View {
        let usingGlass = contrast.state.usesGlass
        let ink = contrast.weatherInk
        let location = model.location

        Group {
            switch model.status {
            case .current(let reading):
                conditions(reading, isStale: false)
            case .stale(let reading):
                conditions(reading, isStale: true)
            case .loading:
                status("Loading weather…", symbol: "cloud")
            case .unavailable:
                status("Weather unavailable", symbol: "exclamationmark.circle")
            }
        }
        .foregroundStyle(ink.color(usingGlass: usingGlass))
        .shadow(color: ink.edgeColor(usingGlass: usingGlass), radius: 1)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .fixedSize()
        .glassEffect(usingGlass ? .regular : .identity, in: .rect(cornerRadius: 12))
        .task(id: location) {
            await model.refresh(for: location)
        }
    }

    private func conditions(_ reading: WeatherReading, isStale: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: reading.symbol)
                .font(.system(size: 19, weight: .regular))
                .frame(width: 22, height: 22)
                .overlay(alignment: .topTrailing) {
                    if isStale {
                        Image(systemName: "clock")
                            .font(.system(size: 9))
                            .opacity(0.6)
                            .offset(x: 4, y: -3)
                            .help("Showing cached weather")
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(Text(reading.condition))
                .accessibilityValue(isStale ? Text("Cached weather") : Text(""))

            Text("\(reading.temperature, format: .number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)))°C")
                .font(.system(size: 16, design: .monospaced))
                .tracking(1.2)
                .accessibilityLabel(Text("\(reading.temperature, format: .number.precision(.fractionLength(0))) degrees Celsius"))
                .offset(y: -5)
                .overlay(alignment: .bottom) {
                    Text(verbatim: model.location)
                        .font(.system(size: 10))
                        .opacity(0.8)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .offset(y: 7)
                        .help(model.location)
                }
        }
    }

    private func status(_ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .regular))
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)

            Text(title)
                .font(.caption)
        }
    }
}
