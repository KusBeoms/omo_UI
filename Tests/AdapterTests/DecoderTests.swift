import AgentKit
import Foundation
import Testing
@testable import JSONLAgent

@MainActor struct DecoderTests {
    private func event(_ object: JSONObject) -> AgentEvent? {
        JSONLDecoder.event(object, engineName: "E")
    }

    @Test func modelDefaults() throws {
        #expect(JSONLDecoder.model(["id": "m"]) == nil)
        let plain = try #require(JSONLDecoder.model(["id": "m", "provider": "p"]))
        #expect(plain.id == "p/m")
        #expect(plain.name == "m")
        #expect(plain.levels == ["off"])
        #expect(!plain.supportsImages)
        #expect(plain.localEndpoint == nil)
        let rich = try #require(JSONLDecoder.model(
            ["id": "m", "provider": "p", "reasoning": true, "input": ["image"], "baseUrl": "http://localhost:9/v1"]))
        #expect(rich.levels.contains("high"))
        #expect(rich.supportsImages)
        #expect(rich.localEndpoint == "localhost:9")
    }

    @Test(arguments: [
        ["tokens": 0, "contextWindow": 100],
        ["tokens": 5],
        ["contextWindow": 100],
    ])
    func incompleteUsageIsIgnored(usage: [String: Int]) {
        #expect(JSONLDecoder.contextUsage(usage) == nil)
    }

    @Test func usagePercentIsDerived() {
        #expect(JSONLDecoder.contextUsage(["tokens": 50, "contextWindow": 200])?.percent == 25)
    }

    @Test func textDelta() {
        let delta: JSONObject = ["type": "message_update", "assistantMessageEvent": ["type": "text_delta", "delta": "a"]]
        guard case .textDelta("a")? = event(delta) else { Issue.record("textDelta 아님"); return }
        #expect(event(["type": "message_update", "assistantMessageEvent": ["type": "thinking_delta", "delta": "a"]]) == nil)
    }

    @Test func abortedMessageIsNotAFailure() {
        let message: JSONObject = ["role": "assistant", "content": "x", "errorMessage": "e", "stopReason": "aborted"]
        guard case .assistantMessage("x", let failure)? = event(["type": "message_end", "message": message]) else {
            Issue.record("assistantMessage 아님"); return
        }
        #expect(failure == nil)
    }

    @Test func connectionErrorIsNetworkFailure() {
        let message: JSONObject = ["role": "assistant", "errorMessage": "Connection error."]
        guard case .assistantMessage(_, let failure?)? = event(["type": "message_end", "message": message]) else {
            Issue.record("실패 없음"); return
        }
        #expect(failure.isNetwork)
    }

    @Test func dialogTitleFallsBackToEngineName() {
        let request: JSONObject = ["type": "extension_ui_request", "method": "question", "id": "q",
                                   "questions": [["question": "Q", "options": [["label": "A"], ["label": "B"]]]]]
        guard case .dialog(let dialog)? = event(request) else { Issue.record("dialog 아님"); return }
        #expect(dialog.title == "E")
        #expect(dialog.kind == .question)
        #expect(dialog.message == "Q\nA · B")
    }

    @Test func unknownRecordsAreDropped() {
        #expect(event(["type": "queue_update"]) == nil)
        #expect(event(["type": "extension_ui_request", "method": "setStatus", "id": "s"]) == nil)
        #expect(event(["type": "extension_ui_request", "method": "notify", "message": "m"]) == nil)
    }

    @Test func historyJoinsToolResults() {
        let items = JSONLDecoder.history([
            ["role": "user", "content": "q"],
            ["role": "assistant", "content": [["type": "toolCall", "id": "t", "name": "bash", "arguments": ["command": "ls"]]]],
            ["role": "toolResult", "toolCallId": "t", "content": [["type": "text", "text": "out"]], "isError": true],
        ])
        #expect(items.map(\.kind) == [.user, .tool(ToolActivity(id: "t", name: "bash", input: "ls", output: "out", done: true, failed: true))])
    }
}
