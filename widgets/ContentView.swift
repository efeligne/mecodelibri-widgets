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
    var color: Color { isDark ? .black : .white }
    var edgeColor: Color { isDark ? .white : .black }
}

private struct MetricProgressStyle: ProgressViewStyle {
    let ink: MetricInk

    func makeBody(configuration: Configuration) -> some View {
        let fraction = configuration.fractionCompleted ?? 0

        ZStack(alignment: .leading) {
            Capsule()
                .fill(ink.color.opacity(0.35))
            GeometryReader { geometry in
                Capsule()
                    .fill(ink.color)
                    .frame(width: geometry.size.width * fraction)
            }
        }
        .frame(height: MetricLayout.barHeight)
    }
}

private func metricRow(_ systemName: String, _ value: Double?, ink: MetricRowInk) -> some View {
    GridRow {
        Image(systemName: systemName)
            .imageScale(.large)
            .foregroundStyle(ink.icon.color)
            .shadow(color: ink.icon.edgeColor.opacity(0.9), radius: 1)
            .frame(width: MetricLayout.iconWidth, height: MetricLayout.rowHeight)

        Group {
            if let value {
                Text((value / 100), format: .percent.precision(.fractionLength(0)))
            } else {
                Text("—")
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(ink.value.color)
        .shadow(color: ink.value.edgeColor.opacity(0.9), radius: 1)
        .padding(.trailing, MetricLayout.trailingInset)
        .frame(width: MetricLayout.valueWidth, height: MetricLayout.rowHeight)

        ProgressView(value: value ?? 0, total: 100)
            .progressViewStyle(MetricProgressStyle(ink: ink.bar))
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

    var body: some View {
        let ink = switch column {
        case .left: contrast.leftRows
        case .right: contrast.rightRows
        }

        Grid(horizontalSpacing: 0, verticalSpacing: MetricLayout.rowSpacing) {
            switch column {
            case .left:
                metricRow("cpu", monitor.cpuUsage, ink: ink[0])
                metricRow("memorychip", monitor.ramUsage, ink: ink[1])
                metricRow("internaldrive", monitor.diskUsage, ink: ink[2])
                metricRow("battery.100", monitor.batteryLevel, ink: ink[3])
            case .right:
                metricRow("speaker.wave.2", monitor.outputVolume, ink: ink[0])
                metricRow("sun.max", monitor.displayBrightness, ink: ink[1])
                metricRow("wifi", monitor.wifiSignal, ink: ink[2])
                metricRow("clock", monitor.dayProgress, ink: ink[3])
            }
        }
    }
}

#Preview {
    let monitor = SystemMonitor()
    let contrast = WallpaperContrast()
    HStack(alignment: .top) {
        ContentView(monitor: monitor, column: .left, contrast: contrast)
        ContentView(monitor: monitor, column: .right, contrast: contrast)
    }
    .task {
        await monitor.run()
    }
}
