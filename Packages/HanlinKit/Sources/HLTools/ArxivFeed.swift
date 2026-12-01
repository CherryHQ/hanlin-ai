import Foundation

public enum ArxivFeed {
    public struct Paper {
        public fileprivate(set) var title = ""
        public fileprivate(set) var summary = ""
        public fileprivate(set) var idLink = ""
        public fileprivate(set) var pdfLink = ""
        public fileprivate(set) var published = ""
        public fileprivate(set) var authors: [String] = []
    }

    public static func url(query: String, count: Int) throws -> URL {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw URLError(.badURL) }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "export.arxiv.org"
        parts.path = "/api/query"
        parts.queryItems = [.init(name: "search_query", value: "all:" + query), .init(name: "start", value: "0"),
                            .init(name: "max_results", value: String(count))]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw URLError(.badURL) }
        return url
    }

    public static func parse(_ data: Data) throws -> [Paper] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse(), parser.parserError == nil, reader.feed, reader.path.isEmpty else { throw URLError(.cannotParseResponse) }
        return reader.papers
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var papers: [Paper] = []
        var path: [String] = []
        var feed = false
        var paper = Paper()
        var captureDepth: Int?
        var text = ""

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            path.append(namespaceURI == "http://www.w3.org/2005/Atom" ? element : "")
            if path == ["feed", "entry", "author", "name"] ||
                (path.count == 3 && path.prefix(2) == ["feed", "entry"] && ["title", "summary", "published", "id"].contains(path[2])) {
                text = ""
                captureDepth = path.count
            }
            if path == ["feed"] { feed = namespaceURI == "http://www.w3.org/2005/Atom" }
            if path == ["feed", "entry"] { paper = Paper() }
            if path == ["feed", "entry", "link"], attributes["type"] == "application/pdf", let url = attributes["href"] {
                paper.pdfLink = url
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { if captureDepth != nil { text += string } }
        func parser(_ parser: XMLParser, foundCDATA data: Data) { if captureDepth != nil { text += String(decoding: data, as: UTF8.self) } }
        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch path {
            case ["feed", "entry", "title"]: paper.title = value
            case ["feed", "entry", "summary"]: paper.summary = value
            case ["feed", "entry", "id"]: paper.idLink = value
            case ["feed", "entry", "published"]: paper.published = String(value.prefix(10))
            case ["feed", "entry", "author", "name"]: paper.authors.append(value)
            case ["feed", "entry"]:
                let url = URL(string: paper.idLink)
                let apiError = url?.host == "arxiv.org" && url?.path == "/api/errors"
                guard !paper.idLink.isEmpty, !paper.title.isEmpty, !apiError else {
                    parser.abortParsing()
                    return
                }
                papers.append(paper)
            default: break
            }
            if path.count == captureDepth { captureDepth = nil; text = "" }
            path.removeLast()
        }
    }
}
