import Foundation

struct LimitBalance: Codable, Equatable {
    var title: String
    var remainingPercent: Int
    var resetsAt: Date
    /// The CLI gave no reset time, so `resetsAt` is only a guess of when the window
    /// would end. Claude prints none for a session that has not started yet.
    var isResetEstimated: Bool? = nil

    var hasKnownReset: Bool { !(isResetEstimated ?? false) }

    /// An untouched window has not started its clock; anything else without a reset
    /// time is simply not reported.
    static func unknownResetText(for balance: LimitBalance) -> String {
        balance.remainingPercent >= 100 ? "Idle · starts on next use" : "Reset time unavailable"
    }
    var usedPercent: Int { max(100 - remainingPercent, 0) }
}

struct CreditBalance: Codable, Equatable {
    var remaining: String
    var hasCredits: Bool
    var unlimited: Bool
}

struct ProviderSnapshot: Equatable {
    var current: LimitBalance?
    var weekly: LimitBalance?
    var credits: CreditBalance?
    var accountEmail: String?
    var planName: String?
}

enum ConnectorError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(message): return message
        }
    }
}

enum ProviderParsing {
    static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? String { return Double(value) }
        return nil
    }

    static func date(_ value: Any?) -> Date? {
        if let timestamp = number(value) {
            return Date(timeIntervalSince1970: timestamp)
        }

        guard let string = value as? String else { return nil }
        let standard = ISO8601DateFormatter()
        if let parsed = standard.date(from: string) {
            return parsed
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: string)
    }

    static func clampPercent(_ value: Int) -> Int {
        min(max(value, 0), 100)
    }

    /// Extracts a JSON object from CLI stdout even if warnings or status lines surround it.
    static func extractJSONObject(from text: String) -> [String: Any]? {
        let clean = text.strippingANSI().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }

        if let data = clean.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }

        for line in clean.split(whereSeparator: \.isNewline).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"),
                  let data = trimmed.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            return object
        }

        if let start = clean.firstIndex(of: "{"),
           let end = clean.lastIndex(of: "}"),
           start < end {
            let slice = String(clean[start...end])
            if let data = slice.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return object
            }
        }

        return nil
    }

    static func cleanError(_ stderr: String, fallback: String) -> String {
        let trimmed = stderr.strippingANSI().trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower.contains("@openai/codex") &&
            lower.contains("enoent") &&
            lower.contains("spawn") {
            return "Codex CLI is installed, but its native executable is missing. Reinstall or update Codex with `npm install -g @openai/codex@latest`, then retry Connect."
        }

        return trimmed.isEmpty ? fallback : trimmed
    }
}

enum CodexRPCParser {
    static func parseRPC(stdout: String, now: Date = Date()) throws -> ProviderSnapshot {
        var primary: LimitBalance?
        var weekly: LimitBalance?
        var credits: CreditBalance?
        var email: String?
        var plan: String?

        for line in stdout.split(whereSeparator: \.isNewline) {
            guard let data = String(line).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = json["id"] as? Int,
                  let result = json["result"] as? [String: Any] else { continue }

            if id == 2, let rateLimits = selectRateLimits(from: result) {
                let parsed = parseRateLimits(rateLimits, now: now)
                primary = parsed.current
                weekly = parsed.weekly
                credits = makeCredits(dictionary: rateLimits["credits"] as? [String: Any])
                if plan == nil {
                    plan = normalizePlan(rateLimits["planType"] as? String)
                }
            }

            if id == 3 {
                let account = result["account"] as? [String: Any] ?? result
                email = (account["email"] as? String) ?? email
                plan = normalizePlan((account["planType"] as? String) ?? (account["plan_type"] as? String)) ?? plan
            }
        }

        guard primary != nil || weekly != nil else {
            throw ConnectorError.message("Could not parse Codex rate limits. Try updating the Codex CLI.")
        }

        return ProviderSnapshot(current: primary, weekly: weekly, credits: credits, accountEmail: email, planName: plan)
    }

    private static func selectRateLimits(from result: [String: Any]) -> [String: Any]? {
        if let direct = result["rateLimits"] as? [String: Any],
           direct["primary"] is [String: Any] || direct["secondary"] is [String: Any] {
            return direct
        }

        if let byID = result["rateLimitsByLimitId"] as? [String: [String: Any]] {
            if let codex = byID["codex"],
               codex["primary"] is [String: Any] || codex["secondary"] is [String: Any] {
                return codex
            }
            if let firstValid = byID.values.first(where: { $0["primary"] is [String: Any] || $0["secondary"] is [String: Any] }) {
                return firstValid
            }
        }

        return result["rateLimits"] as? [String: Any]
    }

    private static func parseRateLimits(_ rateLimits: [String: Any], now: Date) -> (current: LimitBalance?, weekly: LimitBalance?) {
        let primaryDict = rateLimits["primary"] as? [String: Any]
        let secondaryDict = rateLimits["secondary"] as? [String: Any]

        var current: LimitBalance?
        var weekly: LimitBalance?

        let entries: [(dictionary: [String: Any]?, defaultIsWeekly: Bool)] = [
            (primaryDict, false),
            (secondaryDict, true)
        ]

        for entry in entries {
            guard let dictionary = entry.dictionary else { continue }
            let durationMins = ProviderParsing.number(dictionary["windowDurationMins"])
            let isWeekly = durationMins.map { $0 >= 1440 } ?? entry.defaultIsWeekly

            if isWeekly {
                if let balance = makeBalance(title: "Weekly", dictionary: dictionary, defaultInterval: 7 * 24 * 60 * 60, now: now) {
                    if weekly == nil {
                        weekly = balance
                    } else if current == nil {
                        current = balance
                    }
                }
            } else {
                if let balance = makeBalance(title: "Session", dictionary: dictionary, defaultInterval: 5 * 60 * 60, now: now) {
                    if current == nil {
                        current = balance
                    } else if weekly == nil {
                        weekly = balance
                    }
                }
            }
        }

        return (current, weekly)
    }

    private static func makeBalance(
        title: String,
        dictionary: [String: Any],
        defaultInterval: TimeInterval,
        now: Date
    ) -> LimitBalance? {
        guard let used = ProviderParsing.number(dictionary["usedPercent"]) else { return nil }
        let reset = ProviderParsing.number(dictionary["resetsAt"]).map { Date(timeIntervalSince1970: $0) }

        return LimitBalance(
            title: title,
            remainingPercent: ProviderParsing.clampPercent(100 - Int(used.rounded())),
            resetsAt: reset ?? now.addingTimeInterval(defaultInterval),
            isResetEstimated: reset == nil ? true : nil
        )
    }

    private static func makeCredits(dictionary: [String: Any]?) -> CreditBalance? {
        guard let dictionary else { return nil }
        let balance = (dictionary["balance"] as? String) ?? ProviderParsing.number(dictionary["balance"]).map { String(Int($0)) } ?? "0"
        let hasCredits = dictionary["hasCredits"] as? Bool ?? false
        let unlimited = dictionary["unlimited"] as? Bool ?? false
        return CreditBalance(remaining: balance, hasCredits: hasCredits, unlimited: unlimited)
    }

    static func normalizePlan(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "prolite": return "Pro Lite"
        case "self_serve_business_prolite": return "Business Pro Lite"
        case "self_serve_business_usage_based": return "Business Usage"
        case "ent26", "enterprise_cbp_automation", "enterprise_cbp_usage_based": return "Enterprise"
        case "edu_plus": return "Edu Plus"
        case "edu_pro": return "Edu Pro"
        case "unknown": return nil
        default:
            return raw
                .replacingOccurrences(of: "_", with: " ")
                .split(separator: " ")
                .map { word in
                    word.prefix(1).uppercased() + word.dropFirst()
                }
                .joined(separator: " ")
        }
    }
}

enum ClaudeUsageParser {
    struct AuthStatus: Equatable {
        var isLoggedIn: Bool?
        var isFirstParty: Bool?
        var email: String?
        var planName: String?
    }

    static func parseAuthStatus(_ output: String) -> AuthStatus? {
        guard let status = ProviderParsing.extractJSONObject(from: output) else { return nil }
        let loggedInFlag = status["loggedIn"] as? Bool
        let authMethod = status["authMethod"] as? String
        let isLoggedIn: Bool? = if let loggedInFlag {
            loggedInFlag
        } else if let authMethod {
            authMethod.localizedCaseInsensitiveCompare("none") != .orderedSame
        } else {
            nil
        }

        let isFirstParty = (status["apiProvider"] as? String).map {
            $0.localizedCaseInsensitiveCompare("firstParty") == .orderedSame
        }
        let email = (status["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPlan = (status["subscriptionType"] as? String) ?? (status["planTier"] as? String)

        return AuthStatus(
            isLoggedIn: isLoggedIn,
            isFirstParty: isFirstParty,
            email: email?.isEmpty == false ? email : nil,
            planName: normalizePlan(rawPlan)
        )
    }

    static func normalizePlan(_ raw: String?) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch clean.lowercased() {
        case "pro": return "Pro"
        case "max": return "Max"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        default:
            return clean
                .replacingOccurrences(of: "_", with: " ")
                .split(separator: " ")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
    }

    static func extractPrintResultText(from output: String) -> (text: String, isError: Bool) {
        if let json = ProviderParsing.extractJSONObject(from: output),
           let resultText = json["result"] as? String {
            let isError = json["is_error"] as? Bool ?? false
            return (resultText, isError)
        }
        return (output, false)
    }

    static func parseStatusLine(
        _ output: String,
        accountEmail: String? = nil,
        planName: String? = nil,
        now: Date = Date()
    ) -> ProviderSnapshot? {
        guard let json = ProviderParsing.extractJSONObject(from: output),
              let rateLimits = json["rate_limits"] as? [String: Any] else {
            return nil
        }

        let current = makeStatusLineBalance(
            title: "5 hour usage limit",
            dictionary: rateLimits["five_hour"] as? [String: Any],
            fallbackReset: now.addingTimeInterval(5 * 60 * 60)
        )
        let weekly = makeStatusLineBalance(
            title: "Weekly usage limit",
            dictionary: rateLimits["seven_day"] as? [String: Any],
            fallbackReset: now.addingTimeInterval(7 * 24 * 60 * 60)
        )

        // Some Claude Code builds expose the model-specific weekly bucket while
        // the aggregate seven-day bucket is unavailable. It is still a useful,
        // server-provided subscription limit, so show it instead of reporting
        // that Claude is disconnected.
        let weeklyFallback = weekly == nil
            ? (makeStatusLineBalance(
                title: "Weekly Sonnet usage limit",
                dictionary: rateLimits["seven_day_sonnet"] as? [String: Any],
                fallbackReset: now.addingTimeInterval(7 * 24 * 60 * 60)
            ) ?? makeStatusLineBalance(
                title: "Weekly Opus usage limit",
                dictionary: rateLimits["seven_day_opus"] as? [String: Any],
                fallbackReset: now.addingTimeInterval(7 * 24 * 60 * 60)
            ))
            : nil

        guard current != nil || weekly != nil || weeklyFallback != nil else { return nil }
        return ProviderSnapshot(
            current: current,
            weekly: weekly ?? weeklyFallback,
            credits: nil,
            accountEmail: accountEmail,
            planName: planName ?? "Claude"
        )
    }

    private static func makeStatusLineBalance(title: String, dictionary: [String: Any]?, fallbackReset: Date) -> LimitBalance? {
        guard let dictionary,
              let used = ProviderParsing.number(dictionary["used_percentage"] ?? dictionary["usedPercent"] ?? dictionary["utilization"]) else { return nil }

        let reportedReset = ProviderParsing.date(dictionary["resets_at"] ?? dictionary["resetsAt"])
        let usedPercentage = used <= 1 ? used * 100 : used
        return LimitBalance(
            title: title,
            remainingPercent: ProviderParsing.clampPercent(100 - Int(usedPercentage.rounded())),
            resetsAt: reportedReset ?? fallbackReset,
            isResetEstimated: reportedReset == nil
        )
    }

    static func parseUsage(
        _ output: String,
        accountEmail: String? = nil,
        planName: String? = nil,
        now: Date = Date()
    ) throws -> ProviderSnapshot {
        let extracted = extractPrintResultText(from: output)
        let clean = extracted.text.strippingANSI()

        if let snapshot = parseUsageLines(clean, accountEmail: accountEmail, planName: planName, now: now) {
            return snapshot
        }

        let percents = clean.matches(pattern: #"([0-9]{1,3})\s*%\s*(?:remaining|left|available|used)?"#)
            .compactMap { Int($0) }
            .map(ProviderParsing.clampPercent)

        let dates = clean.extractResetDates(now: now)
        if percents.count >= 2 {
            return ProviderSnapshot(
                current: LimitBalance(
                    title: "5 hour usage limit",
                    remainingPercent: normalizeClaudePercent(percents[0], clean),
                    resetsAt: dates.first ?? now.addingTimeInterval(5 * 60 * 60)
                ),
                weekly: LimitBalance(
                    title: "Weekly usage limit",
                    remainingPercent: normalizeClaudePercent(percents[1], clean),
                    resetsAt: dates.dropFirst().first ?? now.addingTimeInterval(7 * 24 * 60 * 60)
                ),
                credits: nil,
                accountEmail: accountEmail,
                planName: planName ?? "Claude"
            )
        }

        if isSessionUsageSummary(clean) {
            throw ConnectorError.message("Claude Code is connected, but this account only exposed session/API usage, not 5-hour and weekly subscription limits. Limit Bar can read Claude limits when Claude Code provides `rate_limits` through its status line.")
        }

        throw ConnectorError.message("Claude Code did not expose 5-hour or weekly usage limits in a recognized format.")
    }

    /// Reads each limit from its own line, e.g.
    /// "Current session: 2% used · resets Sep 25 at 3:49pm (Europe/Kiev)".
    static func parseUsageLines(
        _ text: String,
        accountEmail: String? = nil,
        planName: String? = nil,
        now: Date = Date()
    ) -> ProviderSnapshot? {
        var current: LimitBalance?
        var weekly: LimitBalance?
        var modelWeekly: LimitBalance?

        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            let lower = line.lowercased()
            guard let match = line.matches(pattern: #"([0-9]{1,3})\s*%\s*(?:used|left|remaining)"#).first,
                  let value = Int(match) else { continue }

            let percent = ProviderParsing.clampPercent(value)
            let remaining = lower.contains("% used") ? ProviderParsing.clampPercent(100 - percent) : percent
            let reset = line.extractResetDates(now: now).first

            if lower.contains("session") || lower.contains("5-hour") || lower.contains("5 hour") {
                current = current ?? LimitBalance(
                    title: "5 hour usage limit",
                    remainingPercent: remaining,
                    resetsAt: reset ?? now.addingTimeInterval(5 * 60 * 60),
                    isResetEstimated: reset == nil
                )
            } else if lower.contains("week") {
                let balance = LimitBalance(
                    title: "Weekly usage limit",
                    remainingPercent: remaining,
                    resetsAt: reset ?? now.addingTimeInterval(7 * 24 * 60 * 60),
                    isResetEstimated: reset == nil
                )
                // "Current week (all models)" is the account-wide cap; per-model weekly
                // buckets are only a fallback when it is missing.
                if lower.contains("sonnet") || lower.contains("opus") {
                    modelWeekly = modelWeekly ?? balance
                } else {
                    weekly = weekly ?? balance
                }
            }
        }

        guard current != nil || weekly != nil || modelWeekly != nil else { return nil }
        return ProviderSnapshot(
            current: current,
            weekly: weekly ?? modelWeekly,
            credits: nil,
            accountEmail: accountEmail,
            planName: planName ?? "Claude"
        )
    }

    private static func normalizeClaudePercent(_ value: Int, _ text: String) -> Int {
        let lower = text.lowercased()
        if lower.contains("% used") || lower.contains("utilization") {
            return ProviderParsing.clampPercent(100 - value)
        }
        return value
    }

    private static func isSessionUsageSummary(_ output: String) -> Bool {
        let lower = output.lowercased()
        return lower.contains("total cost:") &&
            lower.contains("total duration") &&
            lower.contains("usage:") &&
            lower.contains("input") &&
            lower.contains("output")
    }
}

enum AntigravityUsageParser {
    static func parseUsage(
        _ output: String,
        accountEmail: String? = nil,
        now: Date = Date()
    ) throws -> ProviderSnapshot {
        guard let root = ProviderParsing.extractJSONObject(from: output) else {
            throw ConnectorError.message("Antigravity CLI did not return quota data in a recognized format. Run `agy usage` in Terminal, then retry.")
        }

        if let status = root["status"] as? String,
           status.localizedCaseInsensitiveCompare("ERROR") == .orderedSame {
            let detail = (root["error"] as? String)
                ?? (root["response"] as? String)
                ?? "Antigravity CLI returned an error while reading usage."
            throw ConnectorError.message(ProviderParsing.cleanError(detail, fallback: "Antigravity CLI could not read usage data."))
        }

        guard let command = root["command"] as? [String: Any],
              let commandData = command["data"] as? [String: Any],
              let groups = commandData["groups"] as? [[String: Any]] else {
            throw ConnectorError.message("Antigravity CLI did not return quota data in a recognized format. Run `agy usage` in Terminal, then retry.")
        }

        var currentBalances: [LimitBalance] = []
        var weeklyBalances: [LimitBalance] = []

        for group in groups {
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }

            for bucket in buckets {
                guard let remaining = ProviderParsing.number(bucket["remaining_fraction"] ?? bucket["remainingFraction"]) else { continue }

                let name = bucket["name"] as? String ?? "Usage limit"
                let window = (bucket["window"] as? String)?.lowercased() ?? ""
                let isWeekly = window.contains("weekly") || name.localizedCaseInsensitiveContains("weekly")
                let isFiveHour = window.contains("5h")
                    || name.localizedCaseInsensitiveContains("five hour")
                    || name.localizedCaseInsensitiveContains("5-hour")
                    || name.localizedCaseInsensitiveContains("5 hour")

                guard isWeekly || isFiveHour else { continue }

                let reportedReset = ProviderParsing.date(bucket["reset_time"] ?? bucket["resetTime"])
                let fallbackReset = now.addingTimeInterval(isWeekly ? 7 * 24 * 60 * 60 : 5 * 60 * 60)
                let percentValue = remaining <= 1 ? (remaining * 100).rounded() : remaining.rounded()

                let balance = LimitBalance(
                    title: name,
                    remainingPercent: ProviderParsing.clampPercent(Int(percentValue)),
                    resetsAt: reportedReset ?? fallbackReset,
                    isResetEstimated: reportedReset == nil ? true : nil
                )

                if isWeekly {
                    weeklyBalances.append(balance)
                } else {
                    currentBalances.append(balance)
                }
            }
        }

        guard !currentBalances.isEmpty || !weeklyBalances.isEmpty else {
            throw ConnectorError.message("Antigravity CLI returned no current or weekly quota buckets. Run `agy usage` in Terminal, then retry.")
        }

        return ProviderSnapshot(
            current: mostConstrained(currentBalances, title: "5-hour limit"),
            weekly: mostConstrained(weeklyBalances, title: "Weekly limit"),
            credits: nil,
            accountEmail: accountEmail,
            planName: nil
        )
    }

    static func parseLoginEmail(from statusOutput: String) -> String? {
        statusOutput.matches(pattern: #"Signed in as\s+([^\s]+@[^\s]+)"#).first
    }

    static func isUnauthenticated(_ output: String) -> Bool {
        let clean = output.strippingANSI().lowercased()
        return clean.contains("not authenticated") ||
            clean.contains("not logged in") ||
            clean.contains("not logged into antigravity") ||
            clean.contains("not signed in") ||
            clean.contains("please login") ||
            clean.contains("please log in") ||
            clean.contains("sign in") ||
            clean.contains("log in again") ||
            clean.contains("login with google") ||
            clean.contains("google account") ||
            clean.contains("unauthorized") ||
            clean.contains("401")
    }

    static func requiresUpdate(_ output: String) -> Bool {
        let clean = output.strippingANSI().lowercased()
        return clean.contains("no longer supported") ||
            clean.contains("agy update") ||
            clean.contains("please update")
    }

    static func isUnsupportedUsageSubcommand(_ output: String) -> Bool {
        let clean = output.strippingANSI().lowercased()
        return clean.contains("unknown command") ||
            clean.contains("unknown flag") ||
            clean.contains("unrecognized") ||
            clean.contains("not a valid") ||
            clean.contains("unexpected argument")
    }

    private static func mostConstrained(_ balances: [LimitBalance], title: String) -> LimitBalance? {
        guard let lowest = balances.min(by: { $0.remainingPercent < $1.remainingPercent }) else { return nil }
        return LimitBalance(
            title: title,
            remainingPercent: lowest.remainingPercent,
            resetsAt: lowest.resetsAt,
            isResetEstimated: lowest.isResetEstimated
        )
    }
}

extension String {
    var shellQuoted: String {
        "'\(replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    func strippingANSI() -> String {
        replacingOccurrences(of: #"\u001B\[[0-9;?]*[A-Za-z]"#, with: "", options: .regularExpression)
    }

    func matches(pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(startIndex..<endIndex, in: self)
        return regex.matches(in: self, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: self) else { return nil }
            return String(self[range])
        }
    }

    /// Reset times mentioned in CLI prose, in the order they appear in the text -
    /// callers rely on index 0 being the first-mentioned window (typically the
    /// session/current limit) and index 1 the second (typically weekly).
    func extractResetDates(now: Date = Date()) -> [Date] {
        struct Occurrence { let location: Int; let date: Date }
        var found: [Occurrence] = []

        func addMatches(pattern: String, unit: TimeInterval) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            let range = NSRange(startIndex..<endIndex, in: self)
            for match in regex.matches(in: self, range: range) {
                guard match.numberOfRanges > 1,
                      let valueRange = Range(match.range(at: 1), in: self),
                      let value = Double(self[valueRange]) else { continue }
                found.append(Occurrence(location: match.range.location, date: now.addingTimeInterval(value * unit)))
            }
        }

        addMatches(pattern: #"resets?\s+(?:in\s+)?([0-9]+)\s*h\b"#, unit: 3600)
        addMatches(pattern: #"resets?\s+(?:in\s+)?([0-9]+)\s*d\b"#, unit: 24 * 3600)

        let absolutePattern = #"resets?\s+([A-Za-z]{3,9})\s+([0-9]{1,2})\s+at\s+([0-9]{1,2})(?::([0-9]{2}))?\s*([ap]m)\s*\(([^)]+)\)"#
        var matchedRanges: [NSRange] = []
        if let regex = try? NSRegularExpression(pattern: absolutePattern, options: [.caseInsensitive]) {
            let range = NSRange(startIndex..<endIndex, in: self)
            for match in regex.matches(in: self, range: range) {
                guard match.numberOfRanges > 6,
                      let monthRange = Range(match.range(at: 1), in: self),
                      let dayRange = Range(match.range(at: 2), in: self),
                      let hourRange = Range(match.range(at: 3), in: self),
                      let ampmRange = Range(match.range(at: 5), in: self),
                      let zoneRange = Range(match.range(at: 6), in: self),
                      let timeZone = TimeZone(identifier: String(self[zoneRange])),
                      let day = Int(self[dayRange]),
                      var hour = Int(self[hourRange])
                else { continue }

                let minute: Int
                if match.range(at: 4).location != NSNotFound, let minuteRange = Range(match.range(at: 4), in: self) {
                    minute = Int(self[minuteRange]) ?? 0
                } else {
                    minute = 0
                }

                let monthFormatter = DateFormatter()
                monthFormatter.locale = Locale(identifier: "en_US_POSIX")
                monthFormatter.dateFormat = "MMM"
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = timeZone
                guard let monthDate = monthFormatter.date(from: String(self[monthRange])) else { continue }
                let month = calendar.component(.month, from: monthDate)

                let isPM = self[ampmRange].lowercased() == "pm"
                if isPM, hour != 12 { hour += 12 }
                if !isPM, hour == 12 { hour = 0 }

                var components = DateComponents()
                components.year = calendar.component(.year, from: now)
                components.month = month
                components.day = day
                components.hour = hour
                components.minute = minute
                components.timeZone = timeZone

                guard var date = calendar.date(from: components) else { continue }
                // A reset time is always ahead of now. Landing more than a few days in
                // the past means the year rolled over, e.g. "Jan 2" parsed in late
                // December with no year in the source text to disambiguate.
                if date < now.addingTimeInterval(-3 * 24 * 3600) {
                    components.year = (components.year ?? 0) + 1
                    if let bumped = calendar.date(from: components) { date = bumped }
                }
                matchedRanges.append(match.range)
                found.append(Occurrence(location: match.range.location, date: date))
            }
        }

        let timeOnlyPattern = #"resets?\s+(?:at\s+)?([0-9]{1,2})(?::([0-9]{2}))?\s*([ap]m)\s*\(([^)]+)\)"#
        if let regex = try? NSRegularExpression(pattern: timeOnlyPattern, options: [.caseInsensitive]) {
            let range = NSRange(startIndex..<endIndex, in: self)
            for match in regex.matches(in: self, range: range) {
                guard !matchedRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                      match.numberOfRanges > 4,
                      let hourRange = Range(match.range(at: 1), in: self),
                      let ampmRange = Range(match.range(at: 3), in: self),
                      let zoneRange = Range(match.range(at: 4), in: self),
                      let timeZone = TimeZone(identifier: String(self[zoneRange])),
                      var hour = Int(self[hourRange])
                else { continue }

                let minute: Int
                if match.range(at: 2).location != NSNotFound, let minuteRange = Range(match.range(at: 2), in: self) {
                    minute = Int(self[minuteRange]) ?? 0
                } else {
                    minute = 0
                }

                let isPM = self[ampmRange].lowercased() == "pm"
                if isPM, hour != 12 { hour += 12 }
                if !isPM, hour == 12 { hour = 0 }

                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = timeZone
                var components = calendar.dateComponents([.year, .month, .day], from: now)
                components.hour = hour
                components.minute = minute
                components.timeZone = timeZone

                guard var date = calendar.date(from: components) else { continue }
                if date < now.addingTimeInterval(-60),
                   let nextDay = calendar.date(byAdding: .day, value: 1, to: date) {
                    date = nextDay
                }
                found.append(Occurrence(location: match.range.location, date: date))
            }
        }

        return found.sorted { $0.location < $1.location }.map(\.date)
    }
}

nonisolated struct ProviderTelemetry: Equatable, Sendable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cachedTokens: Int = 0
    var totalTokens: Int = 0
    var sessionCount: Int = 0
    var tokenBuckets: [Int] = []
    var supportsTokens: Bool = true

    static func formatTokens(_ count: Int) -> String {
        let value = Double(max(count, 0))
        if value >= 1_000_000_000 {
            let scaled = value / 1_000_000_000
            return scaled >= 10 ? String(format: "%.0fB", scaled) : String(format: "%.2fB", scaled)
        }
        if value >= 1_000_000 {
            let scaled = value / 1_000_000
            return scaled >= 100 ? String(format: "%.0fM", scaled) : String(format: "%.1fM", scaled)
        }
        if value >= 1_000 {
            let scaled = value / 1_000
            return scaled >= 100 ? String(format: "%.0fK", scaled) : String(format: "%.1fK", scaled)
        }
        return "\(count)"
    }
}

nonisolated enum LocalTelemetryParser {
    struct ClaudeTokenEvent {
        let messageKey: String
        let sessionKey: String
        let timestamp: Date
        let inputTokens: Int
        let outputTokens: Int
        let cacheWriteTokens: Int
        let cacheReadTokens: Int
    }

    static func parseClaudeJSONL(
        _ content: String,
        fallbackSession: String,
        since cutoff: Date,
        until now: Date,
        bucketCount: Int
    ) -> ProviderTelemetry {
        let events = extractClaudeEvents(from: Data(content.utf8), fallbackSession: fallbackSession)
        return aggregateClaudeEvents(events, since: cutoff, until: now, bucketCount: bucketCount)
    }

    static func parseClaudeJSONLFile(
        at url: URL,
        fallbackSession: String,
        since cutoff: Date,
        until now: Date,
        bucketCount: Int
    ) -> ProviderTelemetry {
        let events = extractClaudeEvents(at: url, fallbackSession: fallbackSession)
        return aggregateClaudeEvents(events, since: cutoff, until: now, bucketCount: bucketCount)
    }

    static func extractClaudeEvents(at url: URL, fallbackSession: String) -> [ClaudeTokenEvent] {
        let marker = Data("\"output_tokens\"".utf8)
        var eventsByKey: [String: ClaudeTokenEvent] = [:]
        var fallbackIndex = 0

        streamMatchingLines(at: url, marker: marker) { lineData in
            parseClaudeLineData(lineData, fallbackSession: fallbackSession, fallbackIndex: &fallbackIndex, into: &eventsByKey)
        }
        return Array(eventsByKey.values)
    }

    static func extractClaudeEvents(from data: Data, fallbackSession: String) -> [ClaudeTokenEvent] {
        let marker = Data("\"output_tokens\"".utf8)
        var eventsByKey: [String: ClaudeTokenEvent] = [:]
        var fallbackIndex = 0

        forEachLine(in: data, marker: marker) { lineData in
            parseClaudeLineData(lineData, fallbackSession: fallbackSession, fallbackIndex: &fallbackIndex, into: &eventsByKey)
        }
        return Array(eventsByKey.values)
    }

    private static func parseClaudeLineData(
        _ lineData: Data,
        fallbackSession: String,
        fallbackIndex: inout Int,
        into eventsByKey: inout [String: ClaudeTokenEvent]
    ) {
        guard let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let tsString = json["timestamp"] as? String,
              let timestamp = parseTimestamp(tsString),
              let message = json["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any] else { return }

        let input = intValue(usage["input_tokens"])
        let output = intValue(usage["output_tokens"])
        let cacheWrite = intValue(usage["cache_creation_input_tokens"])
        let cacheRead = intValue(usage["cache_read_input_tokens"])
        let key = (json["requestId"] as? String)
            ?? (message["id"] as? String)
            ?? {
                fallbackIndex += 1
                return "\(fallbackSession)#\(fallbackIndex)"
            }()
        let sessionKey = (json["sessionId"] as? String) ?? fallbackSession

        eventsByKey[key] = ClaudeTokenEvent(
            messageKey: key,
            sessionKey: sessionKey,
            timestamp: timestamp,
            inputTokens: input,
            outputTokens: output,
            cacheWriteTokens: cacheWrite,
            cacheReadTokens: cacheRead
        )
    }

    static func aggregateClaudeEvents(
        _ events: [ClaudeTokenEvent],
        since cutoff: Date,
        until now: Date,
        bucketCount: Int
    ) -> ProviderTelemetry {
        var telemetry = ProviderTelemetry()
        var sessions = Set<String>()
        var buckets = [Int](repeating: 0, count: max(bucketCount, 0))
        let duration = max(now.timeIntervalSince(cutoff), 1)
        let step = duration / Double(max(bucketCount, 1))

        for event in events where event.timestamp >= cutoff && event.timestamp <= now {
            let directInput = event.inputTokens + event.cacheWriteTokens
            let total = directInput + event.outputTokens + event.cacheReadTokens
            telemetry.inputTokens += directInput
            telemetry.outputTokens += event.outputTokens
            telemetry.cachedTokens += event.cacheReadTokens
            telemetry.totalTokens += total
            sessions.insert(event.sessionKey)

            if bucketCount > 0 {
                let offset = event.timestamp.timeIntervalSince(cutoff)
                let index = min(max(Int(offset / step), 0), bucketCount - 1)
                buckets[index] += total
            }
        }

        telemetry.sessionCount = sessions.count
        telemetry.tokenBuckets = buckets
        return telemetry
    }

    struct CodexTokenEvent {
        let timestamp: Date
        let inputTokens: Int
        let cachedTokens: Int
        let outputTokens: Int
        let totalTokens: Int
    }

    static func parseCodexJSONL(
        _ content: String,
        since cutoff: Date,
        until now: Date,
        bucketCount: Int
    ) -> ProviderTelemetry {
        let events = extractCodexEvents(from: Data(content.utf8))
        return aggregateCodexEvents(events, since: cutoff, until: now, bucketCount: bucketCount)
    }

    static func extractCodexEvents(at url: URL) -> [CodexTokenEvent] {
        let marker = Data("\"token_count\"".utf8)
        var events: [CodexTokenEvent] = []
        var previousCumulativeTotal = -1
        streamMatchingLines(at: url, marker: marker) { lineData in
            parseCodexLineData(lineData, previousCumulativeTotal: &previousCumulativeTotal, into: &events)
        }
        return events
    }

    static func extractCodexEvents(from data: Data) -> [CodexTokenEvent] {
        let marker = Data("\"token_count\"".utf8)
        var events: [CodexTokenEvent] = []
        var previousCumulativeTotal = -1
        forEachLine(in: data, marker: marker) { lineData in
            parseCodexLineData(lineData, previousCumulativeTotal: &previousCumulativeTotal, into: &events)
        }
        return events
    }

    private static func parseCodexLineData(
        _ lineData: Data,
        previousCumulativeTotal: inout Int,
        into events: inout [CodexTokenEvent]
    ) {
        guard let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              (json["type"] as? String) == "event_msg",
              let payload = json["payload"] as? [String: Any],
              (payload["type"] as? String) == "token_count",
              let info = payload["info"] as? [String: Any],
              let totalUsage = info["total_token_usage"] as? [String: Any],
              let lastUsage = info["last_token_usage"] as? [String: Any] else { return }

        let cumulativeTotal = intValue(totalUsage["total_tokens"])
        guard cumulativeTotal != previousCumulativeTotal else { return }
        previousCumulativeTotal = cumulativeTotal

        guard let tsString = json["timestamp"] as? String,
              let timestamp = parseTimestamp(tsString) else { return }

        let input = intValue(lastUsage["input_tokens"])
        let cached = intValue(lastUsage["cached_input_tokens"])
        let output = intValue(lastUsage["output_tokens"])
        let total = max(intValue(lastUsage["total_tokens"]), input + output)

        events.append(CodexTokenEvent(
            timestamp: timestamp,
            inputTokens: max(input - cached, 0),
            cachedTokens: cached,
            outputTokens: output,
            totalTokens: total
        ))
    }

    static func aggregateCodexEvents(
        _ events: [CodexTokenEvent],
        since cutoff: Date,
        until now: Date,
        bucketCount: Int
    ) -> ProviderTelemetry {
        var telemetry = ProviderTelemetry()
        var buckets = [Int](repeating: 0, count: max(bucketCount, 0))
        let duration = max(now.timeIntervalSince(cutoff), 1)
        let step = duration / Double(max(bucketCount, 1))
        var hadEventInRange = false

        for event in events where event.timestamp >= cutoff && event.timestamp <= now {
            hadEventInRange = true
            telemetry.inputTokens += event.inputTokens
            telemetry.cachedTokens += event.cachedTokens
            telemetry.outputTokens += event.outputTokens
            telemetry.totalTokens += event.totalTokens

            if bucketCount > 0 {
                let offset = event.timestamp.timeIntervalSince(cutoff)
                let index = min(max(Int(offset / step), 0), bucketCount - 1)
                buckets[index] += event.totalTokens
            }
        }

        telemetry.sessionCount = hadEventInRange ? 1 : 0
        telemetry.tokenBuckets = buckets
        return telemetry
    }

    private static func streamMatchingLines(at url: URL, marker: Data, handleLine: (Data) -> Void) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        var buffer = Data()
        let chunkSize = 256 * 1024
        let newline: UInt8 = 0x0A

        while true {
            let chunk = (try? handle.read(upToCount: chunkSize)) ?? Data()
            if chunk.isEmpty { break }
            buffer.append(chunk)

            var start = buffer.startIndex
            while let newlineIndex = buffer[start...].firstIndex(of: newline) {
                let lineSlice = buffer[start..<newlineIndex]
                if lineSlice.range(of: marker) != nil {
                    handleLine(Data(lineSlice))
                }
                start = buffer.index(after: newlineIndex)
            }
            if start > buffer.startIndex {
                buffer.removeSubrange(buffer.startIndex..<start)
            }
        }

        if !buffer.isEmpty, buffer.range(of: marker) != nil {
            handleLine(buffer)
        }
    }

    private static func forEachLine(in data: Data, marker: Data, handleLine: (Data) -> Void) {
        let newline: UInt8 = 0x0A
        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: newline) ?? data.endIndex
            let lineSlice = data[start..<end]
            if lineSlice.range(of: marker) != nil {
                handleLine(Data(lineSlice))
            }
            start = end < data.endIndex ? data.index(after: end) : data.endIndex
        }
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let value = raw as? Int { return value }
        if let value = raw as? Double { return Int(value) }
        return 0
    }

    private static func parseTimestamp(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = fractional.date(from: string) {
            return parsed
        }
        return ISO8601DateFormatter().date(from: string)
    }
}
