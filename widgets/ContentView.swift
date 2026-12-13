//
//  ContentView.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import SwiftUI

enum MetricLayout {
    static let rowCount = 4
    static let rowHeight: CGFloat = 50
    static let rowSpacing: CGFloat = -10
    static let iconWidth: CGFloat = 44
    static let valueWidth: CGFloat = 50
    static let barWidth: CGFloat = 150
    static let trailingInset: CGFloat = 10
    static let barHeight: CGFloat = 6
}

private extension MetricInk {
    func color(usingGlass: Bool) -> Color {
        if usingGlass { return .primary }
        return isDark ? .black : .white
    }

    func edgeColor(usingGlass: Bool) -> Color {
        if usingGlass { return .clear }
        return isDark ? .white.opacity(0.9) : .black.opacity(0.9)
    }
}

private struct MetricProgressStyle: ProgressViewStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        let fraction = configuration.fractionCompleted ?? 0

        ZStack(alignment: .leading) {
            Capsule()
                .fill(color.opacity(0.35))
            GeometryReader { geometry in
                Capsule()
                    .fill(color)
                    .frame(width: geometry.size.width * fraction)
            }
        }
        .frame(height: MetricLayout.barHeight)
    }
}

private func metricRow(_ systemName: String, _ value: Double?, ink: MetricRowInk, usingGlass: Bool) -> some View {
    GridRow {
        Image(systemName: systemName)
            .imageScale(.large)
            .foregroundStyle(ink.icon.color(usingGlass: usingGlass))
            .shadow(color: ink.icon.edgeColor(usingGlass: usingGlass), radius: 1)
            .frame(width: MetricLayout.iconWidth, height: MetricLayout.rowHeight)

        Group {
            if let value {
                Text((value / 100), format: .percent.precision(.fractionLength(0)))
            } else {
                Text("—")
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(ink.value.color(usingGlass: usingGlass))
        .shadow(color: ink.value.edgeColor(usingGlass: usingGlass), radius: 1)
        .padding(.trailing, MetricLayout.trailingInset)
        .frame(width: MetricLayout.valueWidth, height: MetricLayout.rowHeight)

        ProgressView(value: value ?? 0, total: 100)
            .progressViewStyle(MetricProgressStyle(color: ink.bar.color(usingGlass: usingGlass)))
            .padding(.trailing, MetricLayout.trailingInset)
            .frame(width: MetricLayout.barWidth)
    }
}

struct ContentView: View {
    enum Column {
        case left
        case right
    }

    let monitor: SystemMonitor
    let column: Column
    let contrast: WallpaperContrast
    let settings: WidgetSettings

    var body: some View {
        let ink = switch column {
        case .left: contrast.leftRows
        case .right: contrast.rightRows
        }

        let usingGlass = settings.liquidGlass
        Grid(horizontalSpacing: 0, verticalSpacing: MetricLayout.rowSpacing) {
            switch column {
            case .left:
                metricRow("cpu", monitor.cpuUsage, ink: ink[0], usingGlass: usingGlass)
                metricRow("memorychip", monitor.ramUsage, ink: ink[1], usingGlass: usingGlass)
                metricRow("internaldrive", monitor.diskUsage, ink: ink[2], usingGlass: usingGlass)
                metricRow("battery.100", monitor.batteryLevel, ink: ink[3], usingGlass: usingGlass)
            case .right:
                metricRow("speaker.wave.2", monitor.outputVolume, ink: ink[0], usingGlass: usingGlass)
                metricRow("sun.max", monitor.displayBrightness, ink: ink[1], usingGlass: usingGlass)
                metricRow("wifi", monitor.wifiSignal, ink: ink[2], usingGlass: usingGlass)
                metricRow("clock", monitor.dayProgress, ink: ink[3], usingGlass: usingGlass)
            }
        }
        .glassEffect(usingGlass ? .regular : .identity, in: .rect(cornerRadius: 18))
    }
}

#Preview {
    let monitor = SystemMonitor()
    let contrast = WallpaperContrast()
    let settings = WidgetSettings()
    HStack(alignment: .top) {
        ContentView(monitor: monitor, column: .left, contrast: contrast, settings: settings)
        ContentView(monitor: monitor, column: .right, contrast: contrast, settings: settings)
    }
    .task {
        await monitor.run()
    }
}
