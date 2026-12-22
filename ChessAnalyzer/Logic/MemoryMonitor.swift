import Darwin
import Foundation
import UIKit
import os.log

/// Logs the process memory footprint into the unified log and reacts to
/// system memory warnings.
///
/// Motivation: jetsam kills leave no crash report — the only record is the
/// kernel/springboard chatter in Console.app. Periodic footprint logs make
/// memory growth visible from a device console during a repro, and a memory
/// warning now actually reclaims something (the engine pool's warm replicas)
/// instead of being ignored.
enum MemoryMonitor {

    private static let log =
        OSLog(subsystem: "com.andrewthieman.ChessAnalyzer", category: "memory")

    /// Start monitoring: footprint samples every 15 s for the process
    /// lifetime, plus a memory-warning observer that purges idle engines.
    static func start() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            let mb = physFootprintMB()
            os_log("Memory warning at %.0f MB — purging idle engines",
                   log: log, type: .default, mb)
            EnginePool.shared.purgeIdle()
        }

        Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15 * 1_000_000_000)
                let mb = physFootprintMB()
                os_log("Footprint %.0f MB (pool idle: %d)",
                       log: log, type: .default, mb, EnginePool.shared.idleCount)
            }
        }

        // Main-thread stall detector: a background sampler round-trips a
        // block through the main queue and measures the delay. Any heavy
        // work leaking back onto the UI thread (or system pressure) shows
        // up here with the current footprint — direct evidence of whether
        // the deep-scout hang is main-thread work or something else.
        Task.detached(priority: .background) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                let start = DispatchTime.now().uptimeNanoseconds
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.main.async { continuation.resume() }
                }
                let stalled = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
                if stalled > 0.4 {
                    os_log("Main thread stalled %.2f s (footprint %.0f MB)",
                           log: log, type: .default, stalled, physFootprintMB())
                }
            }
        }
    }

    /// The process's current memory footprint in MB — the number jetsam
    /// measures against the per-process limit.
    static func physFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count =
            mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Double(info.phys_footprint) / (1024 * 1024)
    }
}
