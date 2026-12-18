import Foundation

@main
struct ProviderParsersTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_797_583_000)

        // 1. Antigravity: `agy usage --json` payload + fractional ISO8601 + missing reset
        let agyJSON = #"""
        {
          "conversation_id": "",
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.7952824,
                      "reset_time": "2026-12-24T07:40:46Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.9450685,
                      "reset_time": "2026-12-18T11:48:00.250Z"
                    }
                  ]
                },
                {
                  "name": "Secondary Group",
                  "buckets": [
                    {
                      "id": "other-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.42
                    }
                  ]
                }
              ]
            }
          }
        }
        """#
        let agySnapshot = try AntigravityUsageParser.parseUsage(agyJSON, accountEmail: "user@example.com", now: now)
        expect(agySnapshot.current?.remainingPercent == 42, "Antigravity picks most constrained 5h bucket")
        expect(agySnapshot.current?.isResetEstimated == true, "Missing reset_time marks reset as estimated")
        expect(agySnapshot.weekly?.remainingPercent == 80, "Antigravity rounds remaining_fraction to percent")
        expect(agySnapshot.weekly?.hasKnownReset == true, "Provided reset_time is marked known")
        expect(agySnapshot.accountEmail == "user@example.com", "Antigravity preserves account email")

        // Antigravity: warning line mixed into stdout still extracts JSON cleanly
        let noisyAgyStdout = "warning: deprecated flag\n\(agyJSON)\n"
        let noisySnapshot = try AntigravityUsageParser.parseUsage(noisyAgyStdout, now: now)
        expect(noisySnapshot.weekly?.remainingPercent == 80, "JSON extraction ignores surrounding warning lines")

        // Antigravity: login --status email extraction
        let loginStatus = "Signed in as fds495648@gmail.com (Google OAuth).\n"
        expect(AntigravityUsageParser.parseLoginEmail(from: loginStatus) == "fds495648@gmail.com",
               "Parses Google account email from agy login --status")

        // Antigravity: JSON error status throws clean error
        var threwErrorStatus = false
        do {
            _ = try AntigravityUsageParser.parseUsage(#"{"status":"ERROR","error":"Quota service unavailable"}"#, now: now)
        } catch {
            threwErrorStatus = error.localizedDescription.contains("Quota service unavailable")
        }
        expect(threwErrorStatus, "Antigravity ERROR status surfaces error message")
        print("PASS antigravity: usage JSON, noisy stdout, fractional/missing resets, and login status")

        // 2. Codex: prolite single-weekly-window in `primary`
        let codexProLiteRPC = """
        {"id":1,"result":{"userAgent":"limit-bar/0.155.1"}}
        {"id":3,"result":{"account":{"type":"chatgpt","email":"a.svitelskyi@gmail.com","planType":"prolite"}}}
        {"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":100,"windowDurationMins":10080,"resetsAt":1797923219},"secondary":null,"credits":{"hasCredits":false,"unlimited":false,"balance":"0"},"planType":"prolite"}}}
        """
        let codexProLite = try CodexRPCParser.parseRPC(stdout: codexProLiteRPC, now: now)
        expect(codexProLite.current == nil, "Codex prolite weekly-only primary must not populate current session")
        expect(codexProLite.weekly?.remainingPercent == 0, "Codex 10080m primary maps to weekly")
        expect(codexProLite.weekly?.title == "Weekly", "Codex 10080m window is titled Weekly")
        expect(codexProLite.planName == "Pro Lite", "Codex prolite formats as Pro Lite")
        expect(codexProLite.accountEmail == "a.svitelskyi@gmail.com", "Codex parses account email")

        // Codex: standard two-window + nullable resetsAt + rateLimitsByLimitId fallback
        let codexDualRPC = """
        {"id":2,"result":{"rateLimits":{"primary":null,"secondary":null,"planType":"plus"},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1797600000},"secondary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":null},"credits":{"hasCredits":true,"unlimited":false,"balance":"12.50"},"planType":"plus"}}}}
        """
        let codexDual = try CodexRPCParser.parseRPC(stdout: codexDualRPC, now: now)
        expect(codexDual.current?.remainingPercent == 75, "Codex 300m window maps to current session")
        expect(codexDual.weekly?.remainingPercent == 60, "Codex 10080m window maps to weekly")
        expect(codexDual.weekly?.hasKnownReset == false, "Codex nullable resetsAt marks reset estimated")
        expect(codexDual.credits?.remaining == "12.50" && codexDual.credits?.hasCredits == true, "Codex parses credits")
        expect(codexDual.planName == "Plus", "Codex normalizes plus plan")
        print("PASS codex: windowDurationMins classification, prolite weekly-only, fallback bucket, and plan names")

        // 3. Claude: `--output-format json` + `claude auth status` + time-only fallback
        let claudePrintJSON = #"""
        {"is_error":false,"subtype":"success","result":"You are currently using your subscription to power your Claude Code usage\n\nCurrent session: 36% used · resets Dec 18 at 1:30pm (Europe/Kiev)\nCurrent week (all models): 99% used · resets Dec 22 at 12pm (Europe/Kiev)\n\nLast 24h · 1058 requests\n  87% Start fresh","local_command":"usage","type":"result"}
        """#
        let claudeAuthJSON = #"""
        {
          "loggedIn": true,
          "authMethod": "claude.ai",
          "apiProvider": "firstParty",
          "email": "a.svitelskyi@gmail.com",
          "subscriptionType": "pro",
          "planTier": "pro"
        }
        """#
        let auth = ClaudeUsageParser.parseAuthStatus(claudeAuthJSON)
        expect(auth?.isLoggedIn == true && auth?.isFirstParty == true, "Claude auth status detects signed-in firstParty")
        expect(auth?.email == "a.svitelskyi@gmail.com" && auth?.planName == "Pro", "Claude auth extracts email and Pro plan")

        let claudeSnapshot = try ClaudeUsageParser.parseUsage(
            claudePrintJSON,
            accountEmail: auth?.email,
            planName: auth?.planName,
            now: now
        )
        expect(claudeSnapshot.current?.remainingPercent == 64, "Claude session parses 36% used as 64% remaining")
        expect(claudeSnapshot.weekly?.remainingPercent == 1, "Claude weekly parses 99% used as 1% remaining")
        expect(claudeSnapshot.current?.hasKnownReset == true && claudeSnapshot.weekly?.hasKnownReset == true, "Claude resets parsed")
        expect(claudeSnapshot.accountEmail == "a.svitelskyi@gmail.com" && claudeSnapshot.planName == "Pro", "Claude carries email and plan")

        // Claude time-only reset & status line opus fallback
        let timeOnlyDates = "Current session: 10% used · resets 11:30pm (Europe/Kiev)".extractResetDates(now: now)
        expect(timeOnlyDates.count == 1, "Time-only reset phrase parses cleanly")

        let opusStatusLine = #"{"rate_limits":{"five_hour":{"used_percentage":15,"resets_at":1797600000},"seven_day_opus":{"utilization":0.5}}}"#
        let statusLineSnapshot = ClaudeUsageParser.parseStatusLine(opusStatusLine, accountEmail: "a.svitelskyi@gmail.com", planName: "Max", now: now)
        expect(statusLineSnapshot?.current?.remainingPercent == 85, "Claude statusLine parses five_hour")
        expect(statusLineSnapshot?.weekly?.remainingPercent == 50, "Claude statusLine falls back to seven_day_opus")
        expect(statusLineSnapshot?.planName == "Max", "Claude statusLine preserves plan name")
        print("PASS claude: JSON usage, auth status, time-only reset, and statusLine opus fallback")

        // 4. Local telemetry: Claude & Codex JSONL token parsing + formatting
        let claudeJSONL = """
        {"timestamp":"2026-12-17T10:00:00Z","requestId":"req_old","sessionId":"s0","message":{"usage":{"input_tokens":500,"output_tokens":500,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}
        {"timestamp":"2026-12-18T08:30:00.123Z","requestId":"req_1","sessionId":"s1","message":{"usage":{"input_tokens":100,"output_tokens":200,"cache_creation_input_tokens":300,"cache_read_input_tokens":400}}}
        {"timestamp":"2026-12-18T08:30:01.000Z","requestId":"req_1","sessionId":"s1","message":{"usage":{"input_tokens":100,"output_tokens":250,"cache_creation_input_tokens":300,"cache_read_input_tokens":400}}}
        """
        let claudeTel = LocalTelemetryParser.parseClaudeJSONL(
            claudeJSONL,
            fallbackSession: "fallback",
            since: Date(timeIntervalSince1970: 1_797_580_800), // 2026-12-18T08:00:00Z
            until: Date(timeIntervalSince1970: 1_797_588_000), // 2026-12-18T10:00:00Z
            bucketCount: 2
        )
        expect(claudeTel.outputTokens == 250 && claudeTel.totalTokens == 1050 && claudeTel.sessionCount == 1,
               "Claude JSONL deduplicates by requestId and filters by cutoff")

        let codexJSONL = """
        {"timestamp":"2026-12-18T08:15:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1000},"last_token_usage":{"input_tokens":800,"cached_input_tokens":600,"output_tokens":200,"total_tokens":1000}}}}
        {"timestamp":"2026-12-18T08:15:05Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1000},"last_token_usage":{"input_tokens":800,"cached_input_tokens":600,"output_tokens":200,"total_tokens":1000}}}}
        {"timestamp":"2026-12-18T09:15:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1500},"last_token_usage":{"input_tokens":400,"cached_input_tokens":300,"output_tokens":100,"total_tokens":500}}}}
        """
        let codexTel = LocalTelemetryParser.parseCodexJSONL(
            codexJSONL,
            since: Date(timeIntervalSince1970: 1_797_580_800),
            until: Date(timeIntervalSince1970: 1_797_588_000),
            bucketCount: 2
        )
        expect(codexTel.totalTokens == 1500 && codexTel.outputTokens == 300 && codexTel.cachedTokens == 900 && codexTel.tokenBuckets == [1000, 500],
               "Codex JSONL deduplicates cumulative token_count events and buckets turns")
        expect(ProviderTelemetry.formatTokens(2_490_000_000) == "2.49B" && ProviderTelemetry.formatTokens(508_000_000) == "508M",
               "Token formatter formats billions and millions cleanly")
        print("PASS telemetry: Claude/Codex JSONL deduplication, cutoff filtering, bucketing, and formatting")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }
}
