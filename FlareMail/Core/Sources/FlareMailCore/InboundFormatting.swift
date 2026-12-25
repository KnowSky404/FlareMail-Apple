#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Terminal projection of the server's safe document into native text.
/// Never feed the input or the output to a browser, HTML importer or Markdown.
/// Element attributes, including temporary CID capabilities, never enter a run.
enum InboundFormatting {
    static let byteLimit = 256 * 1024
    private static let blocks: Set<String> = [
        "p", "blockquote", "pre", "li", "tr", "div", "center", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6"
    ]
    private static let supported = blocks.union([
        "fm-email-html", "fm-email-body", "a", "span", "font", "code", "strong", "em", "b", "i", "u",
        "del", "s", "table", "thead", "tbody", "tfoot", "th", "td", "caption", "colgroup"
    ])
    private static let strong: Set<String> = ["strong", "b", "th", "h1", "h2", "h3", "h4", "h5", "h6"]

    static func project(_ data: Data) throws -> AttributedString {
        let invalid = PREPasswordSession.Failure.invalidResponse
        let end = "</div></body>\n</html>"
        guard data.count <= byteLimit, let doc = String(data: data, encoding: .utf8),
              doc.hasPrefix("<!doctype html>"), doc.hasSuffix(end),
              let marker = doc.range(of: #"<body><div class="fm-email-content">"#)
        else { throw invalid }
        let fragment = doc[marker.upperBound...]
        guard fragment.hasSuffix(end) else { throw invalid }
        // Web serializes normalized, balanced tags. Reject changes in that contract.
        let parts = fragment.dropLast(end.count).utf8.split(separator: 60, maxSplits: 4097, omittingEmptySubsequences: false)
        guard parts.count <= 4097 else { throw invalid }
        var stack: [String] = []
        var text = AttributedString()
        var separator = ""
        var runs = 0
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            var content = part
            var prefix = ""
            if index > 0 {
                // Scan ASCII delimiters as bytes. A combining mark next to an
                // angle bracket cannot hide it inside a grapheme. The server
                // quotes attributes with double quotes. Reject any other form.
                var quoted = false
                let tag = part.prefix { byte in
                    if byte == 34 { quoted.toggle() }
                    return quoted || byte != 62
                }
                guard !quoted, tag.endIndex != part.endIndex else { throw invalid }
                content = part[part.index(after: tag.endIndex)...]
                let closing = tag.first == 47
                let element = tag.dropFirst(closing ? 1 : 0)
                let rawName = element.prefix { $0 != 32 }
                let name = String(decoding: rawName, as: UTF8.self)
                var attributes = element[rawName.endIndex...]
                if closing && !attributes.isEmpty { throw invalid }
                while !attributes.isEmpty {
                    guard attributes.first == 32 else { throw invalid }
                    let key = attributes.dropFirst().prefix { (97...122).contains($0) || $0 == 45 }
                    guard !key.isEmpty, attributes[key.endIndex...].starts(with: [61, 34]) else { throw invalid }
                    let value = attributes[key.endIndex...].dropFirst(2)
                    guard let close = value.firstIndex(of: 34) else { throw invalid }
                    attributes = value[value.index(after: close)...]
                }
                if closing {
                    guard stack.popLast() == name else { throw invalid }
                    if blocks.contains(name) { separator = "\n" }
                    if name == "td" || name == "th" { separator = "  " }
                } else if name == "br" || name == "hr" {
                    separator = "\n"
                } else if name != "img" {
                    guard supported.contains(name), stack.count < 64 else { throw invalid }
                    stack.append(name)
                    if blocks.contains(name) { separator = "\n" }
                    if name == "li" { prefix = "• " }
                    if name == "blockquote" { prefix = "› " }
                }
            }
            let decoded = entities(String(decoding: content, as: UTF8.self)[...])
            var chunk = decoded
            var spaceAfter = false
            if !stack.contains("pre") {
                chunk = decoded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if decoded.first?.isWhitespace == true && separator.isEmpty { separator = " " }
                spaceAfter = decoded.last?.isWhitespace == true
            }
            if chunk.isEmpty && prefix.isEmpty { continue }
            guard runs < 2048 else { throw invalid }
            runs += 1
            var run = AttributedString((runs == 1 ? "" : separator) + prefix + chunk)
            var style: InlinePresentationIntent = []
            if stack.contains(where: strong.contains) { style.insert(.stronglyEmphasized) }
            if stack.contains("em") || stack.contains("i") { style.insert(.emphasized) }
            if stack.contains("pre") || stack.contains("code") { style.insert(.code) }
            if stack.contains("s") || stack.contains("del") { style.insert(.strikethrough) }
            if !style.isEmpty { run.inlinePresentationIntent = style }
            text.append(run)
            separator = spaceAfter ? " " : ""
        }
        guard stack.isEmpty, runs > 0 else { throw invalid }
        return text
    }

    // Decode once, after tokenization. Escaped markup stays literal.
    private static func entities(_ source: Substring) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        var result = ""
        var rest = source[...]
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            rest = rest[rest.index(after: amp)...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else { result += "&"; continue }
            let key = String(rest[..<end])
            if let value = named[key] { result += value }
            else if key.hasPrefix("#") {
                let hex = key.hasPrefix("#x") || key.hasPrefix("#X")
                guard let value = UInt32(key.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                      let scalar = Unicode.Scalar(value), value > 0 else { result += "&"; continue }
                result.unicodeScalars.append(scalar)
            } else { result += "&"; continue }
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }
}
#endif
