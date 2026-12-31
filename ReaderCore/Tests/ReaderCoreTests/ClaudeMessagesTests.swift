import Foundation
import Testing

@testable import ReaderCore

struct ClaudeMessagesTests {
    private let hi = """
        {"type":"stream_event","event":{"type":"content_block_delta","index":1,\
        "delta":{"type":"text_delta","text":"Hi"}}}
        """
    private let goodResult = #"{"type":"result","is_error":false,"result":"Hi"}"#
    private let rejected =
        #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1798757400}}"#

    private func events(_ lines: String...) -> [[AskEvent]] {
        var output = ClaudeOutput()
        return lines.map { output.read($0) }
    }

    private func failure(_ fields: String) -> [AskEvent] {
        events(#"{"type":"result","is_error":true,\#(fields),"result":"x"}"#)[0]
    }

    @Test func theFirstQuestionCarriesThePassage() {
        #expect(
            askMessage("Why?", passage: "Text.", after: nil, earlier: [])
                == "<passage>\nText.\n</passage>\n\nQuestion: Why?")
    }

    @Test func aFollowUpCarriesThePassageOnlyIfItChanged() {
        #expect(askMessage("Why?", passage: "Text.", after: "Text.", earlier: []) == "Question: Why?")
        #expect(
            askMessage("Why?", passage: "New.", after: "Text.", earlier: [])
                == "<passage>\nNew.\n</passage>\n\nQuestion: Why?")
    }

    @Test func aNewProcessIsToldWhatWasSaid() {
        let earlier = [
            AskTurn(passage: "Text.", question: "Who?", answer: "Mole."),
            AskTurn(passage: "Text.", question: "Where?", answer: ""),
        ]
        #expect(
            askMessage("Why?", passage: "Text.", after: "Text.", earlier: earlier) == """
                The discussion so far:

                <passage>
                Text.
                </passage>

                Question: Who?

                Answer: Mole.

                Question: Where?

                Answer: (stopped)

                Now answer this:

                Question: Why?
                """)
    }

    @Test func aNewProcessIsSentAPassageItWasNotToldOf() {
        let earlier = [AskTurn(passage: "Old.", question: "Who?", answer: "Mole.")]
        let message = askMessage("Why?", passage: "New.", after: "New.", earlier: earlier)
        #expect(message.hasSuffix("Now answer this:\n\n<passage>\nNew.\n</passage>\n\nQuestion: Why?"))
    }

    @Test func aNewProcessIsNotToldTheLastPassageTwice() {
        let earlier = [AskTurn(passage: "Text.", question: "Who?", answer: "Mole.")]
        let message = askMessage("Why?", passage: "Text.", after: nil, earlier: earlier)
        #expect(message.hasSuffix("Now answer this:\n\nQuestion: Why?"))
    }

    @Test func aRequestIsOneLineWhateverIsTyped() throws {
        let line = try claudeRequestLine("a \"b\"\nc é")
        #expect(line.filter { $0 == 0x0A }.count == 1 && line.last == 0x0A)
        let object = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
        let message = try #require(object["message"] as? [String: String])
        #expect(object["type"] as? String == "user")
        #expect(message == ["role": "user", "content": "a \"b\"\nc é"])
    }

    @Test func theCommandCanOnlyTalk() {
        #expect(
            claudeArguments.starts(with: [
                "-p", "--model", "claude-sonnet-5-6", "--input-format", "stream-json",
                "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                "--no-session-persistence", "--system-prompt",
            ]))
        #expect(!claudeArguments.contains("--bare"))
    }

    @Test func lettersSplitBetweenReadsArriveWhole() {
        var buffer = LineBuffer()
        let bytes = Data("é😀\nrest".utf8)
        #expect(buffer.append(bytes.prefix(1)) == [])
        #expect(buffer.append(bytes.dropFirst(1).prefix(3)) == [])
        #expect(buffer.append(bytes.dropFirst(4)) == ["é😀"])
        #expect(buffer.append(Data("\n".utf8)) == ["rest"])
    }

    @Test func textArrivesInPieces() {
        #expect(events(hi) == [[.text("Hi")]])
    }

    @Test func thinkingIsNotShown() {
        let thinking = """
            {"type":"stream_event","event":{"type":"content_block_delta","index":1,\
            "delta":{"type":"thinking_delta","thinking":"x"}}}
            """
        #expect(events(thinking) == [[]])
    }

    @Test func aResultEndsTheAnswer() {
        #expect(events(hi, goodResult) == [[.text("Hi")], [.finished]])
    }

    @Test func aResultWithoutPiecesGivesItsText() {
        #expect(events(goodResult) == [[.text("Hi"), .finished]])
    }

    @Test func theNextAnswerStartsAfresh() {
        #expect(events(hi, goodResult, goodResult)[2] == [.text("Hi"), .finished])
    }

    @Test func signedOutIsRecognised() {
        let line = """
            {"type":"result","is_error":true,"api_error_status":null,"api_error":"no_credential",\
            "result":"Not logged in · Please run /login"}
            """
        #expect(events(line) == [[.failed(.signedOut)]])
    }

    @Test(arguments: [401, 403]) func anExpiredSignInIsRecognised(status: Int) {
        #expect(failure(#""api_error_status":\#(status)"#) == [.failed(.signedOut)])
    }

    @Test func theLimitGivesItsResetTime() {
        let result = #"{"type":"result","is_error":true,"api_error_status":429,"result":"x"}"#
        let resets = Date(timeIntervalSince1970: 1_798_757_400)
        #expect(events(rejected, result) == [[], [.failed(.limit(resets: resets))]])
    }

    @Test func a429AloneIsTheLimit() {
        #expect(failure(#""api_error_status":429"#) == [.failed(.limit(resets: nil))])
    }

    @Test func aRejectedRateEventAloneIsTheLimit() {
        let result = #"{"type":"result","is_error":true,"api_error_status":500,"result":"x"}"#
        let resets = Date(timeIntervalSince1970: 1_798_757_400)
        #expect(events(rejected, result) == [[], [.failed(.limit(resets: resets))]])
    }

    @Test func aRejectionIsForgottenWithItsAnswer() {
        let result = #"{"type":"result","is_error":true,"api_error_status":500,"result":"x"}"#
        #expect(events(rejected, goodResult, result)[2] == [.failed(.other)])
    }

    @Test func anAllowedRateEventIsNotAFailure() {
        let allowed = rejected.replacingOccurrences(of: "rejected", with: "allowed")
        #expect(events(allowed, goodResult) == [[], [.text("Hi"), .finished]])
    }

    @Test func repeatedRetriesWithoutAReplyAreNoConnection() {
        let third = #"{"type":"system","subtype":"api_retry","attempt":3,"error_status":null}"#
        let fourth = #"{"type":"system","subtype":"api_retry","attempt":4,"error_status":null}"#
        #expect(events(third, fourth) == [[], [.failed(.noConnection)]])
    }

    @Test func anyOtherErrorIsPlain() {
        #expect(failure(#""api_error_status":500"#) == [.failed(.other)])
    }

    @Test(arguments: ["Warning: this sign-in can end", "[1]", #"{"type":"new"}"#, "{}"])
    func whatIsNotUnderstoodIsPassedOver(line: String) {
        #expect(events(line) == [[]])
    }

    @Test func theLimitSaysWhenItResets() {
        let limit = "You have reached your Claude plan's limit."
        #expect(AskFailure.limit(resets: nil).message == limit)

        let now = Date()
        let time = now.formatted(date: .omitted, time: .shortened)
        #expect(AskFailure.limit(resets: now).message == "\(limit) It resets at \(time).")

        let later = now.addingTimeInterval(3 * 24 * 60 * 60)
        let day = later.formatted(.dateTime.weekday(.wide))
        let laterTime = later.formatted(date: .omitted, time: .shortened)
        #expect(AskFailure.limit(resets: later).message == "\(limit) It resets at \(day) \(laterTime).")
    }

    @Test func answerTextShowsBoldAndItalicOnly() {
        let text = answerText("**to put** *up* [with](https://a.b)\n\n# x")
        #expect(String(text.characters) == "to put up with\n\n# x")
        let emphasised = text.runs.compactMap { run in
            run.inlinePresentationIntent.map { (String(text[run.range].characters), $0) }
        }
        #expect(emphasised.map(\.0) == ["to put", "up"])
        #expect(emphasised.map(\.1) == [InlinePresentationIntent.stronglyEmphasized, .emphasized])
        #expect(text.runs.allSatisfy { $0.link == nil })
    }
}
