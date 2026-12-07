import Foundation

final class OperationProgress: @unchecked Sendable {
    struct Snapshot {
        var fraction: Double?
        var bytesWritten: Int
        var timedOut: Bool
    }

    private let lock = NSLock()
    private let started = ProcessInfo.processInfo.systemUptime
    private let count: Int
    private var updated = ProcessInfo.processInfo.systemUptime
    private var bytes: Double = 0
    private var index = 0
    private var fraction: Double?
    private var bytesWritten = 0

    init(count: Int) { self.count = max(count, 1) }

    func measure(_ files: [URL], recursive: Bool) throws {
        for file in files {
            try Task.checkCancellation()
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if recursive, values?.isDirectory == true,
               let children = FileManager.default.enumerator(at: file, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let child as URL in children {
                    try Task.checkCancellation()
                    addBytes((try? child.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
            } else {
                addBytes(values?.fileSize ?? 0)
            }
        }
    }

    private func addBytes(_ amount: Int) {
        lock.withLock {
            bytes += Double(max(amount, 0))
            updated = ProcessInfo.processInfo.systemUptime
        }
    }

    func begin(_ index: Int) {
        lock.withLock {
            self.index = index
            fraction = nil
            updated = ProcessInfo.processInfo.systemUptime
        }
    }

    func pulse(_ value: Double? = nil) {
        lock.withLock {
            if let value { fraction = min(max(value, 0), 1) }
            updated = ProcessInfo.processInfo.systemUptime
        }
    }

    func wrote(_ bytes: Int) {
        lock.withLock {
            if bytes > bytesWritten {
                bytesWritten = bytes
                updated = ProcessInfo.processInfo.systemUptime
            }
        }
    }

    func snapshot(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Snapshot {
        lock.withLock {
            let idleLimit = 45 + min(600, bytes / 8_388_608)
            let totalLimit = min(21_600, 180 + Double(count) * 15 + bytes / 262_144)
            let completion = fraction.map { (Double(index) + $0) / Double(count) }
                ?? (index > 0 ? Double(index) / Double(count) : nil)
            return Snapshot(fraction: completion, bytesWritten: bytesWritten, timedOut: now - updated >= idleLimit || now - started >= totalLimit)
        }
    }
}
