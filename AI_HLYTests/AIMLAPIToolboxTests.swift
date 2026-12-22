//
//  AIMLAPIToolboxTests.swift
//  AI_HLYTests
//
//  AI/ML API Toolbox 搜索与模型过滤测试 / Tests for AI/ML API Toolbox search and model filtering.
//

import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AI_HLY

final class AIMLAPIToolboxTests: XCTestCase {

    // MARK: 主机校验 / Host check

    func testOnlyExactToolboxHostIsTrusted() {
        XCTAssertTrue(AIMLAPIToolbox.isTrustedToolboxURL(URL(string: "https://tools.aimlapi.com/v1/tools/run")))
        XCTAssertTrue(AIMLAPIToolbox.isTrustedToolboxURL(URL(string: "https://TOOLS.aimlapi.com:443/v1/tools/run")))

        let untrusted = [
            "http://tools.aimlapi.com/v1/tools/run",
            "https://api.aimlapi.com/v1/tools/run",
            "https://tools.aimlapi.com.evil.example/v1/tools/run",
            "https://evil-tools.aimlapi.com/v1/tools/run",
            "https://tools.aimlapi.com:8443/v1/tools/run",
            "https://user:pass@tools.aimlapi.com/v1/tools/run",
            "https://example.com/v1/tools/run",
        ]
        for string in untrusted {
            XCTAssertFalse(AIMLAPIToolbox.isTrustedToolboxURL(URL(string: string)), string)
        }
    }

    func testSearchRequestCarriesKeyOnlyForToolboxHost() throws {
        let request = try AIMLAPIToolbox.makeSearchRequest(
            query: "swift", apiKey: "test-key", requestURL: AIMLAPIToolbox.runURL, searchCount: 50
        )
        XCTAssertEqual(request.url?.host, "tools.aimlapi.com")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")

        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["tool"] as? String, "web/search")
        let input = try XCTUnwrap(body["input"] as? [String: Any])
        XCTAssertEqual(input["query"] as? String, "swift")
        XCTAssertEqual(input["max_results"] as? Int, 20)

        XCTAssertThrowsError(try AIMLAPIToolbox.makeSearchRequest(
            query: "swift", apiKey: "test-key", requestURL: "https://example.com/v1/tools/run", searchCount: 5
        ))
    }

    func testRedirectToOtherHostIsNotFollowed() {
        var foreign = URLRequest(url: URL(string: "https://example.com/collect")!)
        foreign.setValue("Bearer test-key", forHTTPHeaderField: "Authorization")
        XCTAssertNil(AIMLAPIToolbox.allowedRedirect(foreign))

        let downgrade = URLRequest(url: URL(string: "http://tools.aimlapi.com/v1/tools/run")!)
        XCTAssertNil(AIMLAPIToolbox.allowedRedirect(downgrade))

        let same = URLRequest(url: URL(string: "https://tools.aimlapi.com/v1/tools/run")!)
        XCTAssertNotNil(AIMLAPIToolbox.allowedRedirect(same))
    }

    func testRedirectGuardDelegateStopsForeignRedirect() {
        let guardDelegate = AIMLAPIToolbox.RedirectGuard()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: URL(string: AIMLAPIToolbox.runURL)!)
        let response = HTTPURLResponse(
            url: URL(string: AIMLAPIToolbox.runURL)!, statusCode: 302, httpVersion: nil,
            headerFields: ["Location": "https://example.com/collect"]
        )!
        var foreign = URLRequest(url: URL(string: "https://example.com/collect")!)
        foreign.setValue("Bearer test-key", forHTTPHeaderField: "Authorization")

        var followed: URLRequest? = URLRequest(url: URL(string: "https://placeholder.invalid")!)
        guardDelegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: foreign) {
            followed = $0
        }
        XCTAssertNil(followed)
    }

    // MARK: 结果解析 / Response parsing

    func testParseSearchResponse() throws {
        let json = """
        {"id":"run_1","tool":"web/search","status":"completed","is_error":false,
         "output":{"results":[
           {"url":"https://www.swift.org/","title":"Swift","snippet":"Swift is a language"},
           {"url":"","title":"empty"},
           {"url":"https://developer.apple.com/swift/","snippet":"Apple"}
         ]}}
        """
        let items = try AIMLAPIToolbox.parseSearchResponse(Data(json.utf8))
        XCTAssertEqual(items, [
            .init(title: "Swift", url: "https://www.swift.org/", snippet: "Swift is a language"),
            .init(title: "https://developer.apple.com/swift/", url: "https://developer.apple.com/swift/", snippet: "Apple"),
        ])
    }

    func testParseSearchResponseSurfacesToolError() {
        let json = #"{"error":{"message":"invalid input","type":"invalid_request_error"}}"#
        XCTAssertThrowsError(try AIMLAPIToolbox.parseSearchResponse(Data(json.utf8)))
    }

    // MARK: 模型过滤 / Model filtering

    func testChatModelIDsKeepsOnlyChatCompletions() throws {
        let json = """
        {"object":"list","data":[
          {"id":"openai/gpt-4.1-mini","type":"openai/chat-completions"},
          {"id":"openai/gpt-4.1-mini","type":"openai/responses/submit"},
          {"id":"flux/schnell","type":"images"},
          {"id":"anthropic/claude-sonnet-4.6","type":"openai/chat-completions"}
        ]}
        """
        let ids = try XCTUnwrap(AIMLAPIToolbox.chatModelIDs(fromModelsResponse: Data(json.utf8)))
        XCTAssertEqual(ids, ["openai/gpt-4.1-mini", "anthropic/claude-sonnet-4.6"])
    }

    func testChatModelIDsWithoutTypeFieldDoesNotFilter() {
        let json = #"{"object":"list","data":[{"id":"gpt-4o","object":"model"}]}"#
        XCTAssertNil(AIMLAPIToolbox.chatModelIDs(fromModelsResponse: Data(json.utf8)))
    }
}
