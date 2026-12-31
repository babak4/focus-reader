import Foundation
import Testing

@testable import ReaderCore

private let answered = #"echo '{"type":"result","is_error":false}'"#

/// A line of the answer, saying `text` as the shell expands it.
private func says(_ text: String) -> String {
    let line = #"{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"%s"}}}"#
    return "printf '\(line)\\n' \"\(text)\""
}

/// An engine over a shell script that stands in for `claude`, and what it has reported.
@MainActor private final class Rig {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClaudeEngineTests-\(UUID().uuidString)", isDirectory: true)
    let command: URL
    let engine: ClaudeEngine
    private(set) var events: [(id: Int, event: AskEvent)] = []

    /// In `script`, `$dir` is the script's own folder.
    init(_ script: String) throws {
        command = folder.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "#!/bin/sh\ndir=${0%/*}\n\(script)\n".write(to: command, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        engine = ClaudeEngine(candidates: [folder.appendingPathComponent("absent"), command])
        engine.onEvent = { [unowned self] in events.append(($0, $1)) }
    }

    isolated deinit {
        engine.end()
        try? FileManager.default.removeItem(at: folder)
    }

    /// The words of the answers so far, each with its question's id.
    var texts: [(id: Int, text: String)] {
        events.compactMap {
            guard case .text(let text) = $0.event else { return nil }
            return ($0.id, text)
        }
    }

    func written(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The limit is generous, as a busy Mac runs every suite at once. What a test must tell apart from
    /// success takes far longer than this, or never ends.
    func wait(until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !done() {
            try #require(ContinuousClock.now < deadline, "gave up waiting")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Waits until `count` events have arrived in all.
    func wait(forEvents count: Int) async throws {
        try await wait { events.count >= count }
    }
}

@MainActor struct ClaudeEngineTests {
    @Test func oneProcessAnswersEveryQuestion() async throws {
        let rig = try Rig("while read line; do \(says("$$")); \(answered); done")
        #expect(rig.engine.isAvailable && !rig.engine.hasConversation)
        rig.engine.ask("Why?", id: 1)
        #expect(rig.engine.hasConversation)
        try await rig.wait(forEvents: 2)
        rig.engine.ask("And?", id: 2)
        try await rig.wait(forEvents: 4)
        #expect(rig.events.map(\.id) == [1, 1, 2, 2])
        #expect(rig.texts.count == 2 && rig.texts.first?.text == rig.texts.last?.text)
        rig.engine.end()
        #expect(!rig.engine.hasConversation)
    }

    @Test func itIsGivenOnlyAFewVariables() async throws {
        let rig = try Rig("read line; env > \"$dir/env\"; \(answered)")
        rig.engine.ask("Why?", id: 1)
        try await rig.wait(forEvents: 1)
        var variables: [String: String] = [:]
        for line in try rig.written("env").split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            variables[String(parts[0])] = String(parts.last ?? "")
        }
        for name in ["PWD", "SHLVL", "_", "__CF_USER_TEXT_ENCODING"] { variables[name] = nil }
        #expect(variables.keys.sorted() == ["HOME", "PATH", "USER"])
        #expect(variables["PATH"] == "\(rig.folder.path):/usr/bin:/bin")
    }

    @Test func itRunsInAnEmptyFolderThatGoesAfterwards() async throws {
        let rig = try Rig(
            "read line; ls -A | wc -l > \"$dir/count\"; pwd > \"$dir/pwd\"; \(answered); read line")
        rig.engine.ask("Why?", id: 1)
        try await rig.wait(forEvents: 1)
        let folder = try rig.written("pwd")
        #expect(try rig.written("count") == "0")
        #expect(!folder.contains(NSUserName()))
        #expect(FileManager.default.fileExists(atPath: folder))
        rig.engine.end()
        #expect(!FileManager.default.fileExists(atPath: folder))
    }

    @Test func aProcessThatDiesIsAFailure() async throws {
        let rig = try Rig("echo $$ >> \"$dir/runs\"; read line; exit 1")
        rig.engine.ask("Why?", id: 1)
        try await rig.wait(forEvents: 1)
        #expect(!rig.engine.hasConversation)
        rig.engine.ask("Why?", id: 2)
        try await rig.wait(forEvents: 2)
        #expect(rig.events.map(\.id) == [1, 2])
        #expect(rig.events.map(\.event) == [.failed(.ended), .failed(.ended)])
        #expect(Set(try rig.written("runs").split(separator: "\n")).count == 2)
    }

    @Test func anExitAfterTheAnswerIsNoFailure() async throws {
        let rig = try Rig("read line; \(says("$$")); \(answered)")
        rig.engine.ask("Why?", id: 1)
        try await rig.wait { !rig.engine.hasConversation }
        #expect(rig.events.count == 2 && rig.events.last?.event == .finished)
        rig.engine.ask("And?", id: 2)
        try await rig.wait { rig.events.count == 4 && !rig.engine.hasConversation }
        #expect(rig.events.last?.event == .finished)
        #expect(rig.texts.count == 2 && rig.texts.first?.text != rig.texts.last?.text)
    }

    @Test func writingToAClosedPipeIsAFailureNotACrash() async throws {
        let rig = try Rig("exec 0<&-; sleep 30")
        rig.engine.ask(String(repeating: "a", count: 200_000), id: 1)
        try await rig.wait(forEvents: 1)
        #expect(rig.events.map(\.event) == [.failed(.ended)])
        #expect(!rig.engine.hasConversation)
    }

    @Test func aFailedWriteLosesNothingThatWasPrinted() async throws {
        let signedOut = #"{"type":"result","is_error":true,"api_error":"no_credential"}"#
        // It says why only as it is stopped, which is after the write has failed.
        let rig = try Rig("trap 'echo '\\''\(signedOut)'\\''; exit' TERM; exec 0<&-; sleep 30 & wait")
        rig.engine.ask(String(repeating: "a", count: 200_000), id: 1)
        try await rig.wait(forEvents: 1)
        #expect(rig.events.map(\.event) == [.failed(.signedOut)])
    }

    @Test func anExitIsToldWhileSomethingItStartedHoldsThePipe() async throws {
        let rig = try Rig("read line; sleep 30 & exit 1")
        rig.engine.ask("Why?", id: 1)
        try await rig.wait { !rig.events.isEmpty }
        #expect(rig.events.map(\.event) == [.failed(.ended)])
    }

    @Test func anExitIsToldWhileSomethingItStartedKeepsPrinting() async throws {
        // For 30 seconds, or until the pipe is closed.
        let chatter = "i=0; while [ $i -lt 1500 ] && echo x; do i=$((i + 1)); sleep 0.02; done"
        let rig = try Rig("read line; (\(chatter)) & exit 1")
        rig.engine.ask("Why?", id: 1)
        try await rig.wait { !rig.events.isEmpty }
        #expect(rig.events.map(\.event) == [.failed(.ended)])
    }

    @Test func endingKillsAProcessThatWillNotStop() async throws {
        let rig = try Rig("trap '' TERM; \(says("$$")); while :; do sleep 0.1; done")
        rig.engine.ask("Why?", id: 1)
        try await rig.wait(forEvents: 1)
        let pid = try #require(rig.texts.first.flatMap { pid_t($0.text) })
        defer { kill(pid, SIGKILL) }
        rig.engine.end()
        try await rig.wait { kill(pid, 0) != 0 }
    }

    @Test func aProgramThatIsGoneIsAFailure() throws {
        let rig = try Rig(answered)
        try FileManager.default.removeItem(at: rig.command)
        #expect(!rig.engine.isAvailable)
        rig.engine.ask("Why?", id: 1)
        #expect(rig.events.map(\.event) == [.failed(.ended)])
        #expect(!rig.engine.hasConversation)
    }

    @Test func endingStopsTheProcessAndItsReports() async throws {
        let rig = try Rig("while :; do \(says("$$")); sleep 0.1; done")
        rig.engine.end()
        rig.engine.ask("Why?", id: 1)
        try await rig.wait(forEvents: 1)
        let pid = try #require(rig.texts.first.flatMap { pid_t($0.text) })
        rig.engine.end()
        let count = rig.events.count
        try await rig.wait { kill(pid, 0) != 0 }
        try await Task.sleep(for: .milliseconds(500))
        #expect(rig.events.count == count)
    }

    @Test func theUsualPlacesAreLookedInInOrder() {
        #expect(
            ClaudeEngine.usualPlaces.map(\.path) == [
                NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude",
                "/usr/local/bin/claude",
            ])
    }
}
