import Darwin
import Foundation

package struct ProcessMemory: Sendable {
    package let residentBytes: UInt64
    package let peakResidentBytes: UInt64
    package let footprintBytes: UInt64
    package let compressedBytes: UInt64
    package let virtualBytes: UInt64

    package static func read() -> Self? {
        var value = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Self(
            residentBytes: value.resident_size, peakResidentBytes: value.resident_size_peak,
            footprintBytes: value.phys_footprint, compressedBytes: value.compressed, virtualBytes: value.virtual_size)
    }

    package var fields: [String: UInt64] {
        [
            "rss_bytes": residentBytes, "peak_rss_bytes": peakResidentBytes, "physical_footprint_bytes": footprintBytes,
            "compressed_bytes": compressedBytes, "virtual_bytes": virtualBytes,
        ]
    }
    package init(residentBytes: UInt64, peakResidentBytes: UInt64, footprintBytes: UInt64, compressedBytes: UInt64, virtualBytes: UInt64) {
        self.residentBytes = residentBytes
        self.peakResidentBytes = peakResidentBytes
        self.footprintBytes = footprintBytes
        self.compressedBytes = compressedBytes
        self.virtualBytes = virtualBytes
    }
}
