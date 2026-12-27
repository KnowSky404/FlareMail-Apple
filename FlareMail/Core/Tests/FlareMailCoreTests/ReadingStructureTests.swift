#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private func projection(_ fragment: String) throws -> AttributedString {
    let data = Data("""
    <!doctype html>
    <html lang="zh-CN">
    <head><title>安全 HTML 邮件视图</title><style>p {color: red}</style></head>
    <body><div class="fm-email-content">\(fragment)</div></body>
    </html>
    """.utf8)
    return try InboundFormatting.project(data)
}

private func plain(_ fragment: String) throws -> String {
    String(try projection(fragment).characters)
}

@Test func readingStructureProjectsTheSafeReaderDocument() throws {
    let result = try projection("""
    <fm-email-html class="fm-tag-html"><fm-email-body class="fm-tag-body">\
    <h2>Weekly plan</h2><ol><li>Draft<ul><li>Notes</li></ul></li><li>Review</li></ol>\
    <blockquote><p>Check</p></blockquote><pre><code>let x = 1</code></pre>\
    <table><tbody><tr><th>Day</th><th>Task</th></tr><tr><td>Mon</td><td>Read</td></tr></tbody></table>\
    <img src="/api/example?cid_signature=private" alt="Agenda"></fm-email-body></fm-email-html>
    """)
    #expect(String(result.characters) == "Weekly plan\n1. Draft\n  • Notes\n2. Review\n› Check\nlet x = 1\nDay │ Task\nMon │ Read\n[▧ Agenda]")
    let first = try #require(result.runs.first)
    #expect(first[ReadingHeading.self] == 2)
    #expect(first.inlinePresentationIntent == .stronglyEmphasized)
    #expect(result.runs.contains { $0.inlinePresentationIntent == .code })
    #expect(result.runs.allSatisfy { $0.link == nil })
}

@Test func readingStructureKeepsInlineIntentsAndIndependentListCounters() throws {
    for level in 1...6 {
        let title = try projection("<h\(level)>A <i>B</i></h\(level)><p>C</p>")
        #expect(String(title.characters) == "A B\nC")
        let runs = title.runs.filter { $0[ReadingHeading.self] == level }
        #expect(runs.count == 2)
        #expect(runs.allSatisfy { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(runs.last?.inlinePresentationIntent?.contains(.emphasized) == true)
        #expect(title.runs.last?[ReadingHeading.self] == nil)
    }
    let lists = try plain("""
    <ol><li><p><strong>Parent</strong></p><ol><li>One</li><li>Two</li></ol></li>\
    <li>Next</li></ol><ol><li>Restart</li></ol>
    """)
    #expect(lists == "1. Parent\n  1. One\n  2. Two\n2. Next\n1. Restart")
    let quote = try plain("<blockquote><p>A<br>B</p><blockquote>C</blockquote>D</blockquote><p>E</p>")
    #expect(quote == "› A\n› B\n› › C\n› D\nE")
    let cells = try plain("<table><tr><td><p>A</p></td><td>B</td></tr><tr><td></td><td>C</td><td></td></tr></table>")
    #expect(cells == "A │ B\n │ C │ ")
}

@Test func readingStructureKeepsCodeAndEscapedMarkupLiteral() throws {
    let code = try projection("""
    <pre><code>  first\n\tsecond &lt;img src=&quot;x&quot;&gt;</code></pre>\
    <p><a href="https://outside.invalid" title="ignored">[text](url)</a> **plain** &amp;lt;</p>
    """)
    #expect(String(code.characters) == "  first\n\tsecond <img src=\"x\">\n[text](url) **plain** &lt;")
    #expect(code.runs.first?.inlinePresentationIntent == .code)
    #expect(code.runs.last?.inlinePresentationIntent == nil)
    #expect(code.runs.allSatisfy { $0.link == nil })
}

@Test func readingStructureOnlyProjectsInertImageDescriptions() throws {
    let source = #"/api/workspace/messages/email%3Am/attachments/f?inline=1&amp;cid_signature=private"#
    let image = try projection(#"<img src="\#(source)" alt="  预算 &amp; 图表   2026 " style="color:red">"#)
    #expect(String(image.characters) == "[▧ 预算 & 图表 2026]")
    #expect(image.runs.allSatisfy { $0.link == nil })
    #expect(try plain(#"A<img src="\#(source)" title="private">B"#) == "AB")
    for bad in ["", "   ", "https://secret.invalid", "http&#58;//host", "example.test", "cid:secret",
                "CID secret", "cid_signature=private", "mailto:a@b.test", "/api/file", "data:image/png",
                "bad&#x202e;txt", "x\u{2066}link", "x\u{200b}y", "foo&#10;bar", "x\tbar", "[open](url)",
                "&lt;script&gt;run", "bad&amp;#58;link", "&#0;", String(repeating:"a", count:43),
                String(repeating:"图", count:54), String(repeating:"图 ", count:41)] {
        let fragment = #"<p>Visible</p><img src="\#(source)" alt="\#(bad)">"#
        #expect(try plain(fragment) == "Visible")
    }
}

@Test func readingStructureRejectsMalformedAndExcessiveProjection() throws {
    let attributes = (1...33).map { " " + String(repeating: "a", count:$0) + "=\"value\"" }.joined()
    for bad in [
        #"<img src="x" alt="safe" alt="private">"#, #"<p style="a" style="b">body</p>"#,
        #"<p class='bad'>x</p>"#, "<p\(attributes)>body</p>", "<ol><li>X</ol></li>",
        "<script>secret</script>", "<li>orphan</li>", "<td>orphan</td>", "<tr><td>x</td></tr>",
        "<h1>Title\u{202e}test</h1>", "<code>&#0;</code>\u{0001}", "A<\u{0301}script>B",
        String(repeating:"<div>",count:65) + "x" + String(repeating:"</div>",count:65),
        "text" + String(repeating:"<br>",count:4097),
        String(repeating:"<br>x",count:2049),
        String(repeating:"<blockquote>",count:60) + String(repeating:"<br>x",count:1200) +
            String(repeating:"</blockquote>",count:60)
    ] {
        #expect(throws: PREPasswordSession.Failure.invalidResponse) { try projection(bad) }
    }
    let deepest = String(repeating:"<div>",count:64) + "x" + String(repeating:"</div>",count:64)
    #expect(try plain(deepest) == "x")
    #expect(try plain(String(repeating:"<br>x",count:2048)).count == 4095)
    #expect(try plain("x" + String(repeating:"<br>",count:4096)) == "x")
}
#endif
