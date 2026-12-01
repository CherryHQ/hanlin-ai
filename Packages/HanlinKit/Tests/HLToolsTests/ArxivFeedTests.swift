import Foundation
import Testing
import HLTools

@Test func arxivDistinguishesEmptyResultsFromErrorDocuments() throws {
    let atom = "http://www.w3.org/2005/Atom"
    func feed(_ content: String) -> Data { Data(("<feed xmlns='" + atom + "'>" + content + "</feed>").utf8) }
    #expect(try ArxivFeed.parse(feed("")).isEmpty)
    for invalid in [Data("<html>gateway error</html>".utf8), Data("<feed".utf8),
                    feed("<entry><id>http://arxiv.org/api/errors#bad</id><title>Error</title></entry>")] {
        #expect(throws: (any Error).self) { try ArxivFeed.parse(invalid) }
    }
    let paper = try #require(ArxivFeed.parse(feed("""
        <entry><id>https://arxiv.org/abs/test</id><title>A &amp; B</title>
        <summary><![CDATA[a < b]]></summary><author><name>Researcher</name></author>
        <published>2026-11-25T12:34:00Z</published><link href='https://arxiv.org/pdf/test' type='application/pdf'/></entry>
        """)).first)
    #expect(paper.title == "A & B" && paper.summary == "a < b" && paper.authors == ["Researcher"])
    #expect(paper.published == "2026-11-25" && paper.pdfLink.hasSuffix("/pdf/test"))
}

@Test func arxivQueryPreservesUserTextAsOneParameter() throws {
    let term = "C++ & A#1 编译"
    let url = try ArxivFeed.url(query: term, count: 10)
    let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(parts.queryItems?.count == 3)
    #expect(parts.queryItems?.first?.value == "all:" + term)
    #expect(parts.percentEncodedQuery?.contains("%2B%2B") == true)
}
