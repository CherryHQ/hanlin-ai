import Foundation
import SwiftData
import XCTest
@testable import AI_Hanlin

private final class ScriptedChatProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let input = request.httpBodyStream {
                input.open()
                defer { input.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let n = input.read(&buffer, maxLength: buffer.count)
                    if n == 0 { break }
                    guard n > 0 else { throw URLError(.cannotDecodeRawData) }
                    data.append(contentsOf: buffer.prefix(n))
                }
            }
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let results = messages.filter { $0["role"] as? String == "tool" }
            var delta: [String: Any] = [:]
            var finish = "tool_calls"
            let planning = messages.contains { $0["content"] as? String == "Plan an agenda" }
            let prepare = planning && body["tools"] == nil
            if prepare {
                XCTAssertTrue(results.isEmpty)
                finish = "stop"
                delta["content"] = "Prepare fixture agenda"
            } else {
                if planning {
                    let instructions = messages.filter { ($0["content"] as? String)?.contains("Prepare fixture agenda") == true }
                    XCTAssertEqual(instructions.count, 1)
                }
                switch results.count {
                case 0, 1:
                    if let failure = results.first {
                        XCTAssertEqual(failure["tool_call_id"] as? String, "call0")
                        XCTAssertTrue((failure["content"] as? String)?.contains("JSON object") == true)
                    }
                    let arguments = results.isEmpty ? "{" : #"{"title":"Meeting","content":"Agenda","type":"text"}"#
                    delta["tool_calls"] = [["index": 0, "id": "call" + String(results.count),
                        "function": ["name": "create_canvas", "arguments": arguments]]]
                case 2:
                    XCTAssertEqual(results.last?["tool_call_id"] as? String, "call1")
                    XCTAssertTrue((results.last?["content"] as? String)?.contains("Agenda") == true)
                    finish = "stop"
                    delta["content"] = "<p>Ready</p>"
                default: throw URLError(.badServerResponse)
                }
            }
            let event = try JSONSerialization.data(withJSONObject: ["choices": [["index": 0, "delta": delta, "finish_reason": finish]]])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(("data: " + String(decoding: event, as: UTF8.self) + "\n\ndata: [DONE]\n\n").utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

@MainActor
final class ToolRecoveryTests: XCTestCase {
    func testChatRecoversMalformedToolCallAndExecutesCorrectionOnce() async throws {
        try await runCanvasConversation(planning: false)
    }

    func testPlanningExecutesAndCorrectsToolsWithoutRepeatingPlan() async throws {
        try await runCanvasConversation(planning: true)
    }

    private func runCanvasConversation(planning: Bool) async throws {
        let container = try ModelContainer(for: AllModels.self, APIKeys.self, UserInfo.self, HLSkillRecord.self, HLMCPServer.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        context.insert(AllModels(name: "fixture", displayName: "Fixture", position: 1, company: "TEST", supportsToolUse: true))
        context.insert(APIKeys(company: "TEST", key: "fixture", requestURL: "https://test.invalid/v1/chat/completions"))
        context.insert(UserInfo(useCanvas: true))
        try context.save()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedChatProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var approvals = 0
        let manager = APIManager(context: context, temporaryWorkspace: true, modelSession: session) { _ in
            approvals += 1
            return true
        }
        let stream = try await manager.sendStreamRequest(messages: [.init(role: "user", text: planning ? "Plan an agenda" : "Make an agenda", modelName: "fixture", modelDisplayName: "Fixture")],
            modelName: "fixture", groupID: UUID(), ifSearch: false, ifKnowledge: false, ifToolUse: true, ifThink: false,
            ifAudio: false, ifPlanning: planning, thinkingLength: 0, isObservation: false, temperature: 0, topP: 0, maxTokens: 256,
            canvasData: CanvasData(), selectedURLs: nil, selectedPromptsContent: nil, systemMessage: "", selectedImageSize: "", imageReversePrompt: "")
        var canvases: [String] = []
        var plan = ""
        var answer = ""
        for try await event in stream {
            if let canvas = event.canvas_info { canvases.append(canvas.content) }
            plan += event.reasoning ?? ""
            answer += event.content ?? ""
        }
        XCTAssertEqual(plan, planning ? "Prepare fixture agenda" : "")
        XCTAssertEqual(approvals, 1)
        XCTAssertEqual(canvases, ["Agenda"])
        XCTAssertEqual(answer.trimmingCharacters(in: .whitespacesAndNewlines), "<p>Ready</p>")
    }
}
