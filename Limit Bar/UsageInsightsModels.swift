import Foundation

/// Only observed percentages are stored. No account details or session contents.
struct UsageHistorySample: Codable, Identifiable, Equatable {
    let id: UUID
    let provider: String
    let date: Date
    let session: Int?
    let weekly: Int?

    init(provider: String, date: Date, session: Int?, weekly: Int?) {
        id = UUID()
        self.provider = provider
        self.date = date
        self.session = session.map { min(max($0, 0), 100) }
        self.weekly = weekly.map { min(max($0, 0), 100) }
    }
}

enum UsageHistoryPolicy {
    static let retention: TimeInterval = 30 * 86_400
    static let bucket: TimeInterval = 300

    static func recording(_ sample: UsageHistorySample, in samples: [UsageHistorySample]) -> [UsageHistorySample] {
        var kept = samples.filter { $0.date >= sample.date.addingTimeInterval(-retention) && $0.date <= sample.date }
        guard sample.session != nil || sample.weekly != nil else { return kept }
        let slot = floor(sample.date.timeIntervalSince1970 / bucket)
        kept.removeAll { $0.provider == sample.provider && floor($0.date.timeIntervalSince1970 / bucket) == slot }
        kept.append(sample)
        return kept
    }
}

/// One recovery per observed depletion. Unknown windows cannot confirm a recovery.
struct UsageRecoveryState: Codable, Equatable {
    var sessionDepleted = false
    var weeklyDepleted = false

    mutating func observe(session: Int?, weekly: Int?) -> Bool {
        let wasBlocked = sessionDepleted || weeklyDepleted
        if let session {
            if session <= 0 { sessionDepleted = true }
            else if session >= 5 { sessionDepleted = false }
        }
        if let weekly {
            if weekly <= 0 { weeklyDepleted = true }
            else if weekly >= 5 { weeklyDepleted = false }
        }
        return wasBlocked && !sessionDepleted && !weeklyDepleted
    }
}

struct NotificationPreferences: Codable, Equatable {
    var isEnabled: Bool
    var thresholds: [Int]
    // Optional so existing preferences continue to decode.
    var notifyOnRecovery: Bool? = nil

    static let `default` = NotificationPreferences(isEnabled: false, thresholds: [50, 25, 10])

    var normalizedThresholds: [Int] {
        thresholds
            .map { min(max($0, 1), 99) }
            .sorted(by: >)
            .reduce(into: [Int]()) { partialResult, value in
                if !partialResult.contains(value) {
                    partialResult.append(value)
                }
            }
    }
}

struct ProviderRefreshSnapshot: Equatable {
    var lastAttemptAt: Date?
    var lastUpdated: Date?
    var lastActivityAt: Date?
    var lastAttemptFailed: Bool
    var knownResets: [Date]
}

enum RefreshPolicy {
    static func nextDueDate(
        for service: ProviderRefreshSnapshot,
        standardInterval: TimeInterval,
        postResetDelay: TimeInterval = 15,
        resetConfirmWindow: TimeInterval = 180,
        resetRetryLead: TimeInterval = 45,
        resetRetrySpacing: TimeInterval = 20,
        now: Date = Date()
    ) -> Date {
        let lastAttempt = service.lastAttemptAt ?? service.lastUpdated ?? .distantPast
        let standardDue = lastAttempt.addingTimeInterval(standardInterval)

        var earliestResetDue: Date?
        for reset in service.knownResets {
            let candidate: Date?
            if reset > now {
                candidate = reset.addingTimeInterval(postResetDelay)
            } else if reset > now.addingTimeInterval(-resetConfirmWindow),
                      lastAttempt < reset.addingTimeInterval(resetRetryLead) {
                candidate = max(
                    lastAttempt.addingTimeInterval(resetRetrySpacing),
                    reset.addingTimeInterval(postResetDelay)
                )
            } else {
                candidate = nil
            }

            if let candidate, earliestResetDue.map({ candidate < $0 }) ?? true {
                earliestResetDue = candidate
            }
        }

        if let earliestResetDue {
            return min(standardDue, earliestResetDue)
        }
        return standardDue
    }

    static func isDue(
        _ service: ProviderRefreshSnapshot,
        standardInterval: TimeInterval,
        tolerance: TimeInterval = 5,
        now: Date = Date()
    ) -> Bool {
        nextDueDate(for: service, standardInterval: standardInterval, now: now) <= now.addingTimeInterval(tolerance)
    }

    static func shouldRefreshOnOpen(
        _ service: ProviderRefreshSnapshot,
        maxAge: TimeInterval = 15,
        postResetConfirmWindow: TimeInterval = 45,
        now: Date = Date()
    ) -> Bool {
        if service.lastAttemptFailed {
            return true
        }
        guard let lastAttempt = service.lastAttemptAt ?? service.lastUpdated else {
            return true
        }
        if now.timeIntervalSince(lastAttempt) >= maxAge {
            return true
        }
        if let lastActivity = service.lastActivityAt, lastActivity > lastAttempt {
            return true
        }
        if service.knownResets.contains(where: { $0 <= now && lastAttempt < $0.addingTimeInterval(postResetConfirmWindow) }) {
            return true
        }
        return false
    }
}

enum ThresholdNotificationPolicy {
    struct Evaluation: Equatable {
        var notifyLevel: Int?
        var updatedNotifiedLevel: Int?
        var didRearm: Bool
    }

    static func crossedLevel(remaining: Int, thresholds: [Int]) -> Int? {
        thresholds.filter { remaining <= $0 }.min()
    }

    static func evaluate(
        remaining: Int,
        previousNotifiedLevel: Int?,
        thresholds: [Int],
        rearmMargin: Int = 5
    ) -> Evaluation {
        let level = crossedLevel(remaining: remaining, thresholds: thresholds)
        var effectivePrevious = previousNotifiedLevel
        var didRearm = false

        if let previous = previousNotifiedLevel, remaining >= previous + rearmMargin {
            effectivePrevious = level
            didRearm = true
        }

        if let level, effectivePrevious.map({ level < $0 }) ?? true {
            return Evaluation(notifyLevel: level, updatedNotifiedLevel: level, didRearm: didRearm)
        }

        return Evaluation(notifyLevel: nil, updatedNotifiedLevel: effectivePrevious, didRearm: didRearm)
    }
}
