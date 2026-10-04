import Foundation
import Darwin

struct ProcessMemory: Sendable {
    let residentBytes: UInt64
    let peakResidentBytes: UInt64
    let footprintBytes: UInt64
    let compressedBytes: UInt64
    let virtualBytes: UInt64

    static func read() -> Self? {
        var value = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to: integer_t.self,capacity: capacity) {
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Self(residentBytes: value.resident_size,peakResidentBytes: value.resident_size_peak,
            footprintBytes: value.phys_footprint,compressedBytes: value.compressed,virtualBytes: value.virtual_size)
    }

    var fields: [String: UInt64] {
        ["rss_bytes": residentBytes,"peak_rss_bytes": peakResidentBytes,"physical_footprint_bytes": footprintBytes,
         "compressed_bytes": compressedBytes,"virtual_bytes": virtualBytes]
    }
}
