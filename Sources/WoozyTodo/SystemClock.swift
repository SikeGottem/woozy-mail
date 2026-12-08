// When the Mac last woke or booted, read from the kernel. The pill only calls work "live" if it started after this. Held in memory, never stored.
import Foundation

enum SystemClock {
    /// When this process started: the fallback when neither kernel time can be read.
    static let launchedAt = Date()

    /// kern.waketime, then kern.boottime, then the app's launch time.
    static func lastWakeOrBoot() -> Date {
        if let wake = kernelTime("kern.waketime") { return wake }
        if let boot = kernelTime("kern.boottime") { return boot }
        return launchedAt
    }

    private static func kernelTime(_ name: String) -> Date? {
        var value = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0, size == MemoryLayout<timeval>.size, value.tv_sec > 0 else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(value.tv_sec) + TimeInterval(value.tv_usec) / 1_000_000)
        // A time in the future can't be a wake that has happened.
        return date <= Date().addingTimeInterval(60) ? date : nil
    }
}
