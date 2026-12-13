//
//  DiskUsage.swift
//  widgets
//
//  Created by Aleksandr Kositsyn on 13.12.2026.
//

import Foundation

struct DiskUsage {
    static func read() -> Double? {
        let url = FileManager.default.homeDirectoryForCurrentUser

        do {
            let values = try url.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityKey
            ])

            guard let total = values.volumeTotalCapacity,
                  let free = values.volumeAvailableCapacity,
                  total > 0 else {
                print("DiskUsage: unavailable")
                return nil
            }

            let usage = (1.0 - Double(free) / Double(total)) * 100

            print("Total:", total, "Free:", free, "Usage:", usage)

            return usage
        } catch {
            print("DiskUsage:", error)
            return nil
        }
    }
}
