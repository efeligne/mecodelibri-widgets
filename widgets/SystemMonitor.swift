//
//  SystemMonitor.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import SwiftUI

@MainActor
@Observable
final class SystemMonitor {
    private let cpu = CPUUsage()

    private(set) var cpuUsage: Double = 0
    private(set) var ramUsage: Double = 0
    private(set) var diskUsage: Double = 0

    private(set) var batteryLevel: Double?
    private(set) var outputVolume: Double?
    private(set) var displayBrightness: Double?
    private(set) var wifiSignal: Double?
    private(set) var dayProgress = DayProgress.read()

    func run() async {
        async let cpuTask: Void = updateCPU()
        async let ramTask: Void = updateRAM()
        async let diskUsageTask: Void = updateDiskUsage()

        async let systemReadingsTask: Void = updateSystemReadings()

        _ = await (cpuTask, ramTask, diskUsageTask, systemReadingsTask)
    }

    private func updateSystemReadings() async {
        while !Task.isCancelled {
            batteryLevel = BatteryLevel.read()
            outputVolume = OutputVolume.read()
            displayBrightness = DisplayBrightness.read()
            wifiSignal = WiFiSignal.read()
            dayProgress = DayProgress.read()
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func updateCPU() async {
        while !Task.isCancelled {
            cpuUsage = cpu.read() ?? cpuUsage
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func updateRAM() async {
        while !Task.isCancelled {
            ramUsage = RAMUsage.read() ?? ramUsage
            try? await Task.sleep(for: .seconds(15))
        }
    }
    
    private func updateDiskUsage() async {
        while !Task.isCancelled {
            diskUsage = DiskUsage.read() ?? diskUsage
            try? await Task.sleep(for: .seconds(60))
        }
    }
}
