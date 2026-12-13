//
//  ContentView.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import SwiftUI

func metricRow(_ systemName: String, _ value: Double?) -> some View {
    GridRow {
        Image(systemName: systemName)
            .imageScale(.large)
            .padding(.horizontal, 10)
            .frame(height: 50, alignment: .leading)
        
        Group {
            if let value {
                Text((value / 100), format: .percent.precision(.fractionLength(0)))
            } else {
                Text("—")
            }
        }
            .fontDesign(.rounded)
            .padding(.trailing, 10)
            .frame(width: 50, height: 50)
        
        ProgressView(value: value ?? 0, total: 100)
            .progressViewStyle(.linear)
            .tint(.white)
            .controlSize(.mini)
            .padding(.trailing, 10)
            .frame(width: 150)
    }
}

struct ContentView: View {
    enum Column {
        case left
        case right
    }

    let monitor: SystemMonitor
    let column: Column

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: -10) {
            switch column {
            case .left:
                metricRow("cpu", monitor.cpuUsage)
                metricRow("memorychip", monitor.ramUsage)
                metricRow("internaldrive", monitor.diskUsage)
                metricRow("battery.100", monitor.batteryLevel)
            case .right:
                metricRow("speaker.wave.2", monitor.outputVolume)
                metricRow("sun.max", monitor.displayBrightness)
                metricRow("wifi", monitor.wifiSignal)
                metricRow("clock", monitor.dayProgress)
            }
        }
    }
}

#Preview {
    let monitor = SystemMonitor()
    HStack(alignment: .top) {
        ContentView(monitor: monitor, column: .left)
        ContentView(monitor: monitor, column: .right)
    }
    .task {
        await monitor.run()
    }
}
