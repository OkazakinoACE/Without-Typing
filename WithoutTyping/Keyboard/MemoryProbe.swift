import Darwin
import os

/// 目前行程的實際記憶體用量（MB），系統判斷要不要殺鍵盤就是看這個。
func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

/// 距離被系統殺掉還剩多少 MB。
func availableMB() -> Double { Double(os_proc_available_memory()) / 1_048_576 }