import Foundation
import SwiftData
import XCTest
@testable import AI_Hanlin

private final class SilentVisionProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        if url.lastPathComponent == "headers" {
            NotificationCenter.default.post(name: .init("VisionFixtureWaiting"), object: nil)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let event = #"data: {"choices":[{"index":0,"delta":{"content":"partial"}}]}"# + "\n\n"
        client?.urlProtocol(self, didLoad: Data(event.utf8))
        // The connection stays open with no further events until the client cancels it.
    }

    override func stopLoading() {
        NotificationCenter.default.post(name: .init("VisionFixtureStopped"), object: nil)
    }
}

@MainActor
final class VisionCancellationTests: XCTestCase {
    func testStopWhileWaitingForHeaders() async throws { try await checkStop(waitingForHeaders: true) }
    func testStopAfterFirstEventWhileServerIsSilent() async throws { try await checkStop(waitingForHeaders: false) }

    private func checkStop(waitingForHeaders: Bool) async throws {
        let container = try ModelContainer(for: AllModels.self, APIKeys.self, UserInfo.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let model = AllModels(name: "fixture", displayName: "fixture", position: 0, company: "TEST", supportsMultimodal: true)
        context.insert(model)
        context.insert(APIKeys(company: "TEST", key: "fixture", requestURL: "https://fixture.invalid/" + (waitingForHeaders ? "headers" : "body")))
        try context.save()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SilentVisionProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let manager = VisionAPIManager(context: context, session: session)
        let ready = waitingForHeaders ? expectation(forNotification: .init("VisionFixtureWaiting"), object: nil)
                                      : expectation(description: "first SSE event")
        let stopped = expectation(forNotification: .init("VisionFixtureStopped"), object: nil)
        let finished = expectation(description: "consumer finished")
        let consumer = Task {
            defer { finished.fulfill() }
            do {
                let stream = try await manager.sendPhotoStreamRequest(message: [("user", nil, "describe")], modelInfo: model)
                for try await part in stream where part.content == "partial" { ready.fulfill() }
            } catch {
                if !Task.isCancelled { XCTFail("Unexpected error: \(error)") }
            }
        }
        await fulfillment(of: [ready], timeout: 5)
        consumer.cancel()
        await fulfillment(of: [stopped, finished], timeout: 5)
    }
}
