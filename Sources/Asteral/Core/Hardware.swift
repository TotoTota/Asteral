import AsteralBrand
import Foundation
import IOKit
import Metal

struct Hardware {
    let chip: String
    /// 1 for M1, 2 for M2 … nil when unknown.
    let generation: Int?
    let memoryBytes: UInt64
    let gpuCores: Int?
    let osVersion: OperatingSystemVersion
    /// Metal's default ceiling for GPU-resident memory.
    let metalWorkingSet: UInt64
    /// `iogpu.wired_limit_mb` when the user has raised it (0 = macOS default).
    let wiredLimitMB: Int
    /// An M3's or M4's GPU: no neural accelerators, and slow at some of the formats models come in (`SplashModel.m4Copies`).
    let isApple9GPU: Bool

    var memoryGiB: Double { Double(memoryBytes) / 1_073_741_824 }

    var osString: String { "\(osVersion.majorVersion).\(osVersion.minorVersion)" }


    /// Snapshots only (`--gpu-limit <GB>`): draws the pages as on a Mac with this GPU limit.
    static var pretendGPULimit: UInt64?

    /// The GPU budget macOS gives Metal right now.
    var gpuBudgetBytes: UInt64 {
        if let pretend = Self.pretendGPULimit { return pretend }
        if wiredLimitMB > 0 { return UInt64(wiredLimitMB) * 1_048_576 }
        return metalWorkingSet
    }

    /// Memory the engine could take right now without pushing other apps out (see `RAMStats.available`).
    static func availableMemoryBytes() -> Double? { RAMStats.read()?.available }

    static func probe() -> Hardware {
        let brand = sysctlString("machdep.cpu.brand_string") ?? "Apple silicon"
        var generation: Int?
        if let range = brand.range(of: #"M(\d+)"#, options: .regularExpression) {
            generation = Int(brand[range].dropFirst())
        }
        let device = MTLCreateSystemDefaultDevice()
        return Hardware(
            chip: brand,
            generation: generation,
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            gpuCores: gpuCoreCount(),
            osVersion: ProcessInfo.processInfo.operatingSystemVersion,
            metalWorkingSet: device?.recommendedMaxWorkingSetSize ?? UInt64(Double(ProcessInfo.processInfo.physicalMemory) * 0.74), // 17.8 GB of 24
            wiredLimitMB: sysctlInt("iogpu.wired_limit_mb") ?? 0,
            isApple9GPU: device.map { $0.supportsFamily(.apple9) && !$0.supportsFamily(.apple10) } ?? false)
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func gpuCoreCount() -> Int? {
        let matching = IOServiceMatching("AGXAccelerator")
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            if let value = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber {
                return value.intValue
            }
        }
        return nil
    }
}


/// How this Mac's memory is used right now, as macOS counts it (the same numbers Activity Monitor uses).
struct RAMStats {
    var total: Double
    /// Locked in place: macOS itself and GPU memory (a running engine's model and KV cache are here).
    var wired: Double
    /// App memory in active use. macOS won't take this from apps without slowing them down.
    var appsActive: Double
    /// App memory not used lately, which macOS compresses or moves to disk when something needs room.
    var appsIdle: Double
    /// Physical memory holding compressed pages, which macOS can move to disk.
    var compressed: Double
    /// File caches and purgeable memory, which macOS drops first.
    var cached: Double
    var swapUsed: Double
    /// 1 normal, 2 warning, 4 critical (kern.memorystatus_vm_pressure_level).
    var pressure: Int

    var apps: Double { appsActive + appsIdle }
    var free: Double { max(0, total - wired - apps - compressed - cached) }
    /// What an engine can get: everything except locked memory and the app memory in active use. macOS makes the
    /// room by dropping caches, compressing idle app memory and moving compressed memory to disk.
    var available: Double { max(0, total - wired - appsActive) }

    static func read() -> RAMStats? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Double(vm_kernel_page_size)
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let anon = Double(stats.internal_page_count), file = Double(stats.external_page_count)
        let apps = max(0, anon - Double(stats.purgeable_count)) * page
        // macOS counts active pages for apps and files together; the apps' share is split by their sizes.
        let activeShare = anon + file > 0 ? anon / (anon + file) : 1
        let appsActive = min(apps, Double(stats.active_count) * activeShare * page)
        let cached = (file + Double(stats.purgeable_count)) * page
        var swap = xsw_usage(); var swapSize = MemoryLayout<xsw_usage>.size
        let swapUsed = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 ? Double(swap.xsu_used) : 0
        var level: Int32 = 1; var levelSize = MemoryLayout<Int32>.size
        _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)
        return RAMStats(total: total, wired: Double(stats.wire_count) * page, appsActive: appsActive,
                        appsIdle: apps - appsActive, compressed: Double(stats.compressor_page_count) * page,
                        cached: cached, swapUsed: swapUsed, pressure: Int(level))
    }
}

/// Memory per app (the footprint Activity Monitor shows), with helper processes counted under their app:
/// "Microsoft Teams WebView Helper" and "Claude Helper (Renderer)" add to Teams and Claude.
enum AppMemory {
    struct Entry: Identifiable {
        var id: String { name }
        let name: String
        let bytes: Double
        let processes: Int
    }

    /// The apps using the most memory. Processes macOS doesn't let a normal app read (system ones) are left out.
    static func top(_ limit: Int) -> [Entry] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard n > 0 else { return [] }
        var totals: [String: (bytes: Double, count: Int)] = [:]
        var path = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(n) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0, info.ri_phys_footprint > 0 else { continue }
            let name = proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? appName(String(cString: path)) : "pid \(pid)"
            totals[name, default: (0, 0)].bytes += Double(info.ri_phys_footprint)
            totals[name, default: (0, 0)].count += 1
        }
        return totals.map { Entry(name: $0.key, bytes: $0.value.bytes, processes: $0.value.count) }
            .sorted { $0.bytes > $1.bytes }.prefix(limit).map { $0 }
    }

    /// The outermost ".app" in the path (so helpers inside an app count as that app), else the program's name.
    static func appName(_ path: String) -> String {
        // Web pages run in WebKit's own processes (Safari tabs and web views in other apps).
        if path.contains("WebKit.framework") || path.contains("com.apple.WebKit.") { return "Safari and web views" }
        let parts = path.split(separator: "/")
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        let name = String(parts.last ?? Substring(path))
        if name == "llama-server" { return "Asteral engine" }
        if name == "sd-cli" { return "Asteral images" }
        return name
    }
}
