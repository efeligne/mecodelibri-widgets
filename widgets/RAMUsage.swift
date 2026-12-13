//
//  RAMUsage.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import Darwin
import Foundation

struct RAMUsage {
    static func read() -> Double? {
        var info = vm_statistics64_data_t()

        var count = mach_msg_type_number_t(
            MemoryLayout.size(ofValue: info) /
            MemoryLayout<integer_t>.size
        )

        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(
                to: integer_t.self,
                capacity: Int(count)
            ) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return nil }

        let usedPages =
            Double(info.internal_page_count) +
            Double(info.wire_count) +
            Double(info.compressor_page_count) -
            Double(info.purgeable_count)

        let used = usedPages * Double(vm_kernel_page_size)
        let total = Double(ProcessInfo.processInfo.physicalMemory)

        return used / total * 100
    }
}
