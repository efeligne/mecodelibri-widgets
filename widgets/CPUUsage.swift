//
//  CPUUsage.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import Darwin
import Foundation

final class CPUUsage {
    private var previous: [UInt32]?

    func read() -> Double? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout.size(ofValue: info) /
            MemoryLayout<integer_t>.size
        )

        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 4) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return nil }

        let ticks = [
            info.cpu_ticks.0,
            info.cpu_ticks.1,
            info.cpu_ticks.2,
            info.cpu_ticks.3
        ]

        defer { previous = ticks }

        guard let previous else { return nil }

        let delta = zip(ticks, previous).map {
            Double($0.0 &- $0.1)
        }

        let total = delta.reduce(0, +)

        guard total > 0 else { return nil }

        return (1 - delta[Int(CPU_STATE_IDLE)] / total) * 100
    }
}
