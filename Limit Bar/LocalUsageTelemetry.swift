import Foundation
import Combine

private actor TelemetryFileCache {
    struct CachedClaudeFile {
        let modified: Date
        let size: Int
        let events: [LocalTelemetryParser.ClaudeTokenEvent]
    }

    struct CachedCodexFile {
        let modified: Date
        let size: Int
        let events: [LocalTelemetryParser.CodexTokenEvent]
    }

    private var claudeCache: [URL: CachedClaudeFile] = [:]
    private var codexCache: [URL: CachedCodexFile] = [:]

    func claudeEvents(for url: URL, modified: Date, size: Int, fallbackSession: String) -> [LocalTelemetryParser.ClaudeTokenEvent] {
        if let cached = claudeCache[url], cached.modified == modified, cached.size == size {
            return cached.events
        }
        let events = LocalTelemetryParser.extractClaudeEvents(at: url, fallbackSession: fallbackSession)
        claudeCache[url] = CachedClaudeFile(modified: modified, size: size, events: events)
        return events
    }

    func codexEvents(for url: URL, modified: Date, size: Int) -> [LocalTelemetryParser.CodexTokenEvent] {
        if let cached = codexCache[url], cached.modified == modified, cached.size == size {
            return cached.events
        }
        let events = LocalTelemetryParser.extractCodexEvents(at: url)
        codexCache[url] = CachedCodexFile(modified: modified, size: size, events: events)
        return events
    }
}

@MainActor
final class LocalUsageTelemetryStore: ObservableObject {
    static let shared = LocalUsageTelemetryStore()

    @Published private(set) var telemetryByProvider: [LimitService: ProviderTelemetry] = [:]
    @Published private(set) var isLoading = false

    private nonisolated let fileCache = TelemetryFileCache()
    private var loadedDuration: TimeInterval?
    private var loadedAt: Date?
    private var activeTask: Task<Void, Never>?

    func refreshIfNeeded(duration: TimeInterval, bucketCount: Int, force: Bool = false) {
        if !force,
           loadedDuration == duration,
           let loadedAt,
           Date().timeIntervalSince(loadedAt) < 30 {
            return
        }

        activeTask?.cancel()
        isLoading = true
        let cache = fileCache

        activeTask = Task { [weak self] in
            let now = Date()
            let cutoff = now.addingTimeInterval(-duration)

            await withTaskGroup(of: (LimitService, ProviderTelemetry).self) { group in
                group.addTask(priority: .userInitiated) {
                    let result = await Self.scanClaude(since: cutoff, until: now, bucketCount: bucketCount, cache: cache)
                    return (.claude, result)
                }
                group.addTask(priority: .userInitiated) {
                    let result = await Self.scanCodex(since: cutoff, until: now, bucketCount: bucketCount, cache: cache)
                    return (.codex, result)
                }
                group.addTask(priority: .userInitiated) {
                    let result = Self.scanAntigravity(since: cutoff, until: now, bucketCount: bucketCount)
                    return (.antigravity, result)
                }

                for await (service, telemetry) in group {
                    guard !Task.isCancelled, let self else { return }
                    self.telemetryByProvider[service] = telemetry
                }
            }

            guard !Task.isCancelled, let self else { return }
            self.loadedDuration = duration
            self.loadedAt = Date()
            self.isLoading = false
        }
    }

    private nonisolated static func collectClaudeFiles(since cutoff: Date) -> [(url: URL, modified: Date, size: Int)] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [(URL, Date, Int)] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey]) else { continue }
            if values.isDirectory == true {
                if url.lastPathComponent.contains("-Library-Application-Support-") {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.pathExtension == "jsonl",
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified >= cutoff else { continue }
            files.append((url, modified, values.fileSize ?? 0))
        }
        return files
    }

    private nonisolated static func collectCodexFiles(since cutoff: Date) -> [(url: URL, modified: Date, size: Int)] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [(URL, Date, Int)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified >= cutoff else { continue }
            files.append((url, modified, values.fileSize ?? 0))
        }
        return files
    }

    private nonisolated static func scanClaude(
        since cutoff: Date,
        until now: Date,
        bucketCount: Int,
        cache: TelemetryFileCache
    ) async -> ProviderTelemetry {
        let files = collectClaudeFiles(since: cutoff)
        var combined = ProviderTelemetry()
        var buckets = [Int](repeating: 0, count: max(bucketCount, 0))
        var fileCount = 0

        for entry in files {
            let events = await cache.claudeEvents(
                for: entry.url,
                modified: entry.modified,
                size: entry.size,
                fallbackSession: entry.url.deletingPathExtension().lastPathComponent
            )
            let parsed = LocalTelemetryParser.aggregateClaudeEvents(
                events,
                since: cutoff,
                until: now,
                bucketCount: bucketCount
            )
            guard parsed.totalTokens > 0 || parsed.sessionCount > 0 else { continue }

            fileCount += max(parsed.sessionCount, 1)
            combined.inputTokens += parsed.inputTokens
            combined.outputTokens += parsed.outputTokens
            combined.cachedTokens += parsed.cachedTokens
            combined.totalTokens += parsed.totalTokens
            for index in buckets.indices where index < parsed.tokenBuckets.count {
                buckets[index] += parsed.tokenBuckets[index]
            }
        }

        combined.sessionCount = fileCount
        combined.tokenBuckets = buckets
        return combined
    }

    private nonisolated static func scanCodex(
        since cutoff: Date,
        until now: Date,
        bucketCount: Int,
        cache: TelemetryFileCache
    ) async -> ProviderTelemetry {
        let files = collectCodexFiles(since: cutoff)
        var combined = ProviderTelemetry()
        var buckets = [Int](repeating: 0, count: max(bucketCount, 0))

        for entry in files {
            let events = await cache.codexEvents(for: entry.url, modified: entry.modified, size: entry.size)
            let parsed = LocalTelemetryParser.aggregateCodexEvents(
                events,
                since: cutoff,
                until: now,
                bucketCount: bucketCount
            )
            guard parsed.totalTokens > 0 || parsed.sessionCount > 0 else { continue }

            combined.sessionCount += parsed.sessionCount
            combined.inputTokens += parsed.inputTokens
            combined.outputTokens += parsed.outputTokens
            combined.cachedTokens += parsed.cachedTokens
            combined.totalTokens += parsed.totalTokens
            for index in buckets.indices where index < parsed.tokenBuckets.count {
                buckets[index] += parsed.tokenBuckets[index]
            }
        }

        combined.tokenBuckets = buckets
        return combined
    }

    private nonisolated static func scanAntigravity(since cutoff: Date, until now: Date, bucketCount: Int) -> ProviderTelemetry {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let directories = [
            home.appendingPathComponent(".gemini/antigravity/conversations", isDirectory: true),
            home.appendingPathComponent(".gemini/antigravity-cli/conversations", isDirectory: true)
        ]

        var activeConversations = 0
        var buckets = [Int](repeating: 0, count: max(bucketCount, 0))
        let duration = max(now.timeIntervalSince(cutoff), 1)
        let step = duration / Double(max(bucketCount, 1))

        for directory in directories {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in urls {
                let ext = url.pathExtension
                guard ext == "db" || ext == "pb" else { continue }
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate,
                      modified >= cutoff,
                      modified <= now else { continue }

                activeConversations += 1
                if bucketCount > 0 {
                    let offset = modified.timeIntervalSince(cutoff)
                    let index = min(max(Int(offset / step), 0), bucketCount - 1)
                    buckets[index] += 1
                }
            }
        }

        return ProviderTelemetry(
            sessionCount: activeConversations,
            tokenBuckets: buckets,
            supportsTokens: false
        )
    }
}
