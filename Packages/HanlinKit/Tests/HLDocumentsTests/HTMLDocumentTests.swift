import Foundation
import Testing
import HLDocuments

@Test func readerExtractsArticleMetadataAndDecodesEntitiesOnce() throws {
    let article = HTMLDocument("""
    <!doctype html><head><title>Home</title><meta property=og:title content="Home automation &amp; sensors">
    <base href="/assets/"><link href='logo.png?a=1&amp;b=2' rel="shortcut icon"></head>
    <nav>Products</nav><main><article data-info="a > b"><h1>测量</h1><div><p>A &amp;amp; B &#x1f600;</p>
    <p>3 < 5 &copy; &NotEqualTilde;</p><script>let h='<article>wrong';</script></div></article></main>
    <footer>Footer</footer>
    """)
    #expect(article.title == "Home automation & sensors")
    #expect(article.content == "测量\nA &amp; B 😀\n3 < 5 © ≂̸")
    #expect(article.favicon(relativeTo: URL(string: "https://example.org:8443/test")!)?.absoluteString == "https://example.org:8443/assets/logo.png?a=1&b=2")
}

@Test func readerPreservesSiblingSectionsAndPlainTextWithoutRepeatingParents() {
    let html = "<div><p>First</p></div><div><p>Other</p></div><aside>hidden</aside>"
    #expect(HTMLDocument(html).content == "First\nOther")
    #expect(HTMLDocument("<p>one <b>bold</b> end<!-- ignore -->").content == "one bold end")
    #expect(HTMLDocument("<script>text</script><div hidden>ignore</div>").content.isEmpty)
}

@Test func htmlInputUsesDeclaredCharsetAndBOMBeforeHTTPCharset() throws {
    let source = "<meta charset=windows-1252><article>Café</article>"
    let latin = try #require(source.data(using: .windowsCP1252))
    #expect(try HTMLDocument(data: latin).content == "Café")
    let utf8 = Data([0xef,0xbb,0xbf]) + Data(source.utf8)
    #expect(try HTMLDocument(data: utf8, encodingName: "windows-1252").content == "Café")
}
