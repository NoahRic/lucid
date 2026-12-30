import Foundation
import os

public struct DiagnosticEvent: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let ts: String
    public let category: String
    public let event: String
    public let status: String
    public let durationMs: Int?
    public let details: [String: String]

    public init(
        ts: Date = Date(),
        category: String,
        event: String,
        status: String = "ok",
        durationMs: Int? = nil,
        details: [String: String] = [:]
    ) {
        self.id = UUID().uuidString
        self.ts = ISO8601DateFormatter.lucidDiagnostic.string(from: ts)
        self.category = category
        self.event = event
        self.status = status
        self.durationMs = durationMs
        self.details = details
    }
}

private extension ISO8601DateFormatter {
    static let lucidDiagnostic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

/// Lightweight, PII-redacted JSONL ring-buffer logger saved in `Documents/diagnostics.jsonl`.
/// Pullable directly off a connected iPhone via:
/// `xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier dev.noahric.lucidgravity --source Documents/diagnostics.jsonl --destination /tmp/diagnostics.jsonl`
public final class LucidDiagnosticsLog: @unchecked Sendable {
    public static let shared = LucidDiagnosticsLog()

    private let lock = NSLock()
    private let logger = Logger(subsystem: "dev.noahric.lucidgravity", category: "telemetry")
    private let maxEntries = 400
    private let trimThreshold = 500
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    public let fileURL: URL
    private let mirrorURL: URL?

    public init(fileURL: URL? = nil) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let docsLog = docs.appendingPathComponent("diagnostics.jsonl")

        if let fileURL {
            self.fileURL = fileURL
            self.mirrorURL = nil
        } else if let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedStore.appGroupID
        ) {
            self.fileURL = groupURL.appendingPathComponent("diagnostics.jsonl")
            // Mirror into app Documents/ so `xcrun devicectl device copy from` can always pull it
            self.mirrorURL = Bundle.main.bundlePath.hasSuffix(".appex") ? nil : docsLog
        } else {
            self.fileURL = docsLog
            self.mirrorURL = nil
        }
    }

    public func record(
        category: String,
        event: String,
        status: String = "ok",
        durationMs: Int? = nil,
        details: [String: String] = [:]
    ) {
        let entry = DiagnosticEvent(
            category: category,
            event: event,
            status: status,
            durationMs: durationMs,
            details: Self.redact(details)
        )

        let summary = entry.details
            .sorted(by: { $0.key < $1.key })
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        let durPart = durationMs.map { " (\($0)ms)" } ?? ""
        logger.info("[\(category, privacy: .public)] \(event, privacy: .public) status=\(status, privacy: .public)\(durPart, privacy: .public) \(summary, privacy: .public)")

        guard let lineData = try? encoder.encode(entry),
              var lineString = String(data: lineData, encoding: .utf8) else {
            return
        }
        lineString.append("\n")

        lock.lock()
        defer { lock.unlock() }

        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if FileManager.default.fileExists(atPath: fileURL.path) {
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                if let bytes = lineString.data(using: .utf8) {
                    try? handle.write(contentsOf: bytes)
                }
            }
        } else {
            try? lineString.write(to: fileURL, atomically: true, encoding: .utf8)
        }

        trimIfNeededLocked()
        if let mirrorURL {
            try? FileManager.default.createDirectory(at: mirrorURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: fileURL) {
                try? data.write(to: mirrorURL, options: .atomic)
            }
        }
    }

    public func readRecent(limit: Int = 200) -> [DiagnosticEvent] {
        lock.lock()
        let raw = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        lock.unlock()

        let lines = raw.split(separator: "\n", omittingEmptySubsequences: true)
        let tail = lines.suffix(limit)
        return tail.compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(DiagnosticEvent.self, from: data)
        }.reversed()
    }

    public func exportJSONL() -> String {
        lock.lock()
        defer { lock.unlock() }
        return (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func trimIfNeededLocked() {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count > trimThreshold else { return }
        let kept = lines.suffix(maxEntries).joined(separator: "\n") + "\n"
        try? kept.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    private static let sensitiveKeyFragments = [
        "token", "password", "secret", "jwt", "auth", "vin", "email", "lat", "lon", "uid"
    ]

    private static func redact(_ input: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        out.reserveCapacity(input.count)
        for (k, v) in input {
            let lk = k.lowercased()
            if sensitiveKeyFragments.contains(where: { lk.contains($0) }) {
                out[k] = "[redacted]"
            } else {
                out[k] = v
            }
        }
        return out
    }
}
