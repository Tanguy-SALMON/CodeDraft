import XCTest
@testable import Features

/// Exercises the `claude` stream-json parser/state machine on fixture strings — it never spawns
/// the real CLI, so the suite is hermetic. (#20)
final class ClaudeServiceTests: XCTestCase {

    // MARK: Text deltas

    func testTextDeltaProducesDeltaEvent() {
        let line = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello"}}}"#
        let (events, finished) = ClaudeStreamParser.parseLine(line)
        XCTAssertEqual(events, [.delta("Hello")])
        XCTAssertFalse(finished)
    }

    func testNonTextDeltaIsIgnored() {
        let line = #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text"}}}"#
        let (events, finished) = ClaudeStreamParser.parseLine(line)
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(finished)
    }

    // MARK: Result / done

    func testSuccessfulResultProducesDoneWithSessionID() {
        let line = #"{"type":"result","is_error":false,"session_id":"abc-123"}"#
        let (events, finished) = ClaudeStreamParser.parseLine(line)
        XCTAssertTrue(finished)
        XCTAssertEqual(events, [.done(sessionID: "abc-123")])
    }

    func testResultEmitsUsageBeforeDone() {
        let line = #"{"type":"result","is_error":false,"session_id":"s","usage":{"input_tokens":100,"output_tokens":50,"cache_read_input_tokens":200},"total_cost_usd":0.0125,"model":"claude-sonnet-4"}"#
        let (events, finished) = ClaudeStreamParser.parseLine(line)
        XCTAssertTrue(finished)
        XCTAssertEqual(events.count, 2)
        guard case .usage(let usage) = events[0] else { return XCTFail("expected usage first") }
        XCTAssertEqual(usage.contextTokens, 350)        // 100 + 50 + 200
        XCTAssertEqual(usage.contextWindow, 200_000)
        XCTAssertEqual(usage.costUSD, 0.0125)
        XCTAssertEqual(usage.model, "Sonnet")
        XCTAssertEqual(events[1], .done(sessionID: "s"))
    }

    func testOneMillionContextWindowDetectedFromModelTag() {
        let line = #"{"type":"result","is_error":false,"session_id":"s","usage":{"input_tokens":10},"model":"claude-opus-4-8[1m]"}"#
        let (events, _) = ClaudeStreamParser.parseLine(line)
        guard case .usage(let usage) = events.first else { return XCTFail("expected usage") }
        XCTAssertEqual(usage.contextWindow, 1_000_000)
        XCTAssertEqual(usage.model, "Opus")
    }

    // MARK: Errors & quota

    func testGenericErrorResultProducesFailed() {
        let line = #"{"type":"result","is_error":true,"result":"Something broke"}"#
        let (events, finished) = ClaudeStreamParser.parseLine(line)
        XCTAssertTrue(finished)
        XCTAssertEqual(events, [.failed("Something broke")])
    }

    func testUsageLimitErrorProducesQuotaExceededWithEpoch() {
        let line = #"{"type":"result","is_error":true,"result":"Claude AI usage limit reached|1900000000"}"#
        let (events, finished) = ClaudeStreamParser.parseLine(line)
        XCTAssertTrue(finished)
        guard case .quotaExceeded(let date) = events.first else { return XCTFail("expected quotaExceeded") }
        XCTAssertEqual(date, Date(timeIntervalSince1970: 1_900_000_000))
    }

    func testQuotaWithoutEpochHasNilResetDate() {
        let line = #"{"type":"result","is_error":true,"result":"You have hit the usage limit, try later"}"#
        let (events, _) = ClaudeStreamParser.parseLine(line)
        guard case .quotaExceeded(let date) = events.first else { return XCTFail("expected quotaExceeded") }
        XCTAssertNil(date)
    }

    // MARK: Tool use / result

    func testAssistantToolUseProducesToolStarted() {
        let line = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/x/y/foo.swift","old_string":"a\nb","new_string":"a\nb\nc"}}]}}"#
        let (events, finished) = ClaudeStreamParser.parseLine(line)
        XCTAssertFalse(finished)
        guard case .toolStarted(let id, let name, let summary, let path) = events.first
        else { return XCTFail("expected toolStarted") }
        XCTAssertEqual(id, "t1")
        XCTAssertEqual(name, "Edit")
        XCTAssertEqual(path, "foo.swift")
        XCTAssertTrue(summary.contains("foo.swift"))
        XCTAssertTrue(summary.contains("+3"))    // 3 lines in new_string
        XCTAssertTrue(summary.contains("−2"))    // 2 lines in old_string
    }

    func testAssistantTextBlockProducesNoToolEvents() {
        // text blocks stream via stream_event deltas; the assistant message must not re-emit them
        let line = #"{"type":"assistant","message":{"content":[{"type":"text","text":"hi"}]}}"#
        let (events, _) = ClaudeStreamParser.parseLine(line)
        XCTAssertTrue(events.isEmpty)
    }

    func testUserToolResultProducesToolFinished() {
        let line = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":false,"content":[{"type":"text","text":"line1\nline2\nline3"}]}]}}"#
        let (events, _) = ClaudeStreamParser.parseLine(line)
        guard case .toolFinished(let id, let summary, let isError) = events.first
        else { return XCTFail("expected toolFinished") }
        XCTAssertEqual(id, "t1")
        XCTAssertFalse(isError)
        XCTAssertEqual(summary, "3 lines")
    }

    func testUserToolResultStringContentSingleLine() {
        let line = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t9","content":"ok"}]}}"#
        let (events, _) = ClaudeStreamParser.parseLine(line)
        guard case .toolFinished(_, let summary, _) = events.first else { return XCTFail() }
        XCTAssertEqual(summary, "ok")
    }

    // MARK: Robustness

    func testBlankLineIsNoop() {
        XCTAssertEqual(ClaudeStreamParser.parseLine("").events.count, 0)
        XCTAssertFalse(ClaudeStreamParser.parseLine("").finished)
    }

    func testMalformedJSONIsNoop() {
        let (events, finished) = ClaudeStreamParser.parseLine("{not json")
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(finished)
    }

    func testUnknownTypeIsIgnored() {
        let (events, finished) = ClaudeStreamParser.parseLine(#"{"type":"system","subtype":"init"}"#)
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(finished)
    }

    // MARK: Whole-turn replay (state machine over a transcript)

    func testReplayOfAFullTurn() {
        let transcript = [
            #"{"type":"system","subtype":"init","session_id":"s1"}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Let me "}}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"read it."}}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"r1","name":"Read","input":{"file_path":"/a/b.txt"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"r1","content":"hello world"}]}}"#,
            #"{"type":"result","is_error":false,"session_id":"s1","usage":{"output_tokens":12}}"#,
        ]

        var collected: [ClaudeEvent] = []
        var stoppedAtIndex: Int?
        for (i, line) in transcript.enumerated() {
            let (events, finished) = ClaudeStreamParser.parseLine(line)
            collected.append(contentsOf: events)
            if finished { stoppedAtIndex = i; break }
        }

        // The terminal result is the last line, so the loop consumes the whole transcript.
        XCTAssertEqual(stoppedAtIndex, transcript.count - 1)

        // Expected ordered event stream.
        XCTAssertEqual(collected[0], .delta("Let me "))
        XCTAssertEqual(collected[1], .delta("read it."))
        guard case .toolStarted(let tid, let tname, _, let tpath) = collected[2] else { return XCTFail() }
        XCTAssertEqual(tid, "r1"); XCTAssertEqual(tname, "Read"); XCTAssertEqual(tpath, "b.txt")
        guard case .toolFinished(let fid, let fsummary, _) = collected[3] else { return XCTFail() }
        XCTAssertEqual(fid, "r1"); XCTAssertEqual(fsummary, "hello world")
        guard case .usage = collected[4] else { return XCTFail("expected usage") }
        XCTAssertEqual(collected.last, .done(sessionID: "s1"))
    }
}
