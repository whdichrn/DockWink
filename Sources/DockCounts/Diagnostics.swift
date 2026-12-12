import Foundation

/// Only accessed from the diagnostic queue. Reserve a whole segment on rotation
/// so an event never has to scan the directory on the UI thread.
final class DiagnosticFiles {
    let folder: URL
    private let segmentLimit: Int
    private let capacity: Int
    private let fm = FileManager.default
    private let clock = ISO8601DateFormatter()
    private var current: URL?
    private var size = 0

    init(folder: URL, segmentLimit: Int = 2_000_000, capacity: Int = 20_000_000) {
        self.folder = folder
        self.segmentLimit = segmentLimit
        self.capacity = capacity
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func prepare() throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func files() throws -> [URL] {
        guard fm.fileExists(atPath: folder.path) else { return [] }
        return try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            .filter { url in
                guard url.lastPathComponent.wholeMatch(of: #/DockCounts-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}\.log/#) != nil else { return false }
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return values.isRegularFile == true && values.isSymbolicLink != true
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func clear() throws {
        current = nil
        for file in try files() { try fm.removeItem(at: file) }
    }

    func prune(at now: Date) throws {
        current = nil
        let oldest = "DockCounts-" + clock.string(from: now.addingTimeInterval(-6 * 86400)).prefix(10)
        var remaining = capacity
        for file in try files().reversed() {
            let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if file.lastPathComponent < oldest || bytes > remaining {
                try fm.removeItem(at: file)
            } else {
                remaining -= bytes
            }
        }
    }

    func append(_ message: String, at now: Date) throws {
        let timestamp = clock.string(from: now)
        let prefix = "DockCounts-" + timestamp.prefix(10) + "-"
        let data = Data("\(timestamp) \(message)\n".utf8)
        guard data.count <= segmentLimit else { return }
        if current?.lastPathComponent.hasPrefix(prefix) != true || size + data.count > segmentLimit {
            try prepare()
            try prune(at: now)
            let existing = try files()
            let last = existing.last { $0.lastPathComponent.hasPrefix(prefix) }
            let bytes = try last?.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if let last, bytes + data.count <= segmentLimit {
                current = last
                size = bytes
            } else {
                let suffix = last.flatMap { Int($0.deletingPathExtension().lastPathComponent.suffix(6)) } ?? 0
                let next = folder.appendingPathComponent(prefix + String(format: "%06d.log", suffix + 1))
                try Data().write(to: next, options: .withoutOverwriting)
                current = next
                size = 0
            }
            var remaining = capacity - segmentLimit
            for file in existing.reversed() where file.lastPathComponent != current?.lastPathComponent {
                let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                if bytes > remaining { try fm.removeItem(at: file) } else { remaining -= bytes }
            }
        }
        guard let current else { return }
        do {
            let handle = try FileHandle(forWritingTo: current)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            size += data.count
        } catch {
            self.current = nil
            throw error
        }
    }
}

final class DiagnosticLog {
    static let shared = DiagnosticLog()
    private let queue = DispatchQueue(label: "DockCounts.diagnostics", qos: .utility)
    private let files = DiagnosticFiles(folder: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DockCounts", isDirectory: true))
    private var enabled = false
    private var last = [String: String]()
    private var cleanup: DispatchSourceTimer?

    func configure(enabled: Bool) {
        queue.async { [self] in
            if cleanup == nil {
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now(), repeating: 3600)
                timer.setEventHandler { [weak self] in try? self?.files.prune(at: Date()) }
                timer.resume()
                cleanup = timer
            }
            self.enabled = enabled
            last.removeAll()
            if enabled { try? files.append("session version=\(ProjectLinks.version)", at: Date()) }
        }
    }

    // Only pass structural information here. Never pass titles, document paths or AX payloads.
    func record(_ event: String, changed key: String? = nil) {
        let time = Date()
        queue.async { [self] in
            guard enabled else { return }
            if let key {
                guard last[key] != event else { return }
                if last.count >= 1024 { last.removeAll() }
                last[key] = event
            }
            try? files.append(event, at: time)
        }
    }

    func manage(clear: Bool, completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async { [self] in
            let result = Result {
                if clear {
                    try files.clear()
                    last.removeAll()
                } else {
                    try files.prepare()
                }
                return files.folder
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
