import Foundation
import Network
import WebKit
import XCTest
@testable import AI_Hanlin

@MainActor
final class RenderedWebPageTests: XCTestCase {
    func testRenderedDOMAndFormNavigation() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        defer { server.cancel() }
        let listening = expectation(description: "loopback listener")
        let queue = DispatchQueue(label: "hanlin.browser.fixture")
        server.stateUpdateHandler = { state in if case .ready = state { listening.fulfill() } }
        server.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { _, _, _, _ in
                let html = """
                <html><head><title>Fixture</title></head><body><nav>Menu</nav><main></main>
                <script>document.querySelector('main').textContent='Rendered agenda';</script>
                <form action="/submitted"><button>submit</button></form></body></html>
                """
                let response = "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\n\r\n" + html
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        server.start(queue: queue)
        await fulfillment(of: [listening], timeout: 10)
        let port = try XCTUnwrap(server.port)
        let initial = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/start"))
        let browser = RenderedWebPage(url: initial)
        XCTAssertFalse(browser.view.configuration.websiteDataStore.isPersistent)
        browser.start()
        func waitUntil(_ predicate: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertTrue(predicate(), browser.failure ?? "Timed out waiting for WebKit")
        }
        try await waitUntil { browser.ready || browser.failure != nil }
        let captured = await browser.capture()
        XCTAssertTrue(captured, browser.failure ?? "No content")
        XCTAssertEqual(browser.result?.content, "Rendered agenda")
        XCTAssertEqual(browser.result?.title, "Fixture")
        _ = try await browser.view.evaluateJavaScript("document.querySelector('button').click(); null")
        try await waitUntil { browser.submission != nil }
        XCTAssertEqual(browser.submission?.path, "/submitted")
        browser.resolveSubmission(false)
        XCTAssertEqual(browser.view.url, initial)
        _ = try await browser.view.evaluateJavaScript("document.querySelector('button').click(); null")
        try await waitUntil { browser.submission != nil }
        browser.resolveSubmission(true)
        try await waitUntil { browser.ready && browser.address.path == "/submitted" }
    }
}
