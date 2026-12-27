#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

public struct ReadingHeading: AttributedStringKey {
    public typealias Value = Int
    public static let name = "com.knowsky404.flaremail.readingHeading"
}

/// Terminal projection of the server's safe document into native text.
/// Never pass either side to a browser, HTML importer or Markdown parser.
enum InboundFormatting {
    static let byteLimit = 256 * 1024
    private static let invalid = PREPasswordSession.Failure.invalidResponse
    private static let headings = ["h1":1, "h2":2, "h3":3, "h4":4, "h5":5, "h6":6]
    private static let blocks: Set<String> = [
        "p", "blockquote", "pre", "li", "tr", "div", "center", "ul", "ol", "table", "caption",
        "h1", "h2", "h3", "h4", "h5", "h6"
    ]
    private static let supported = blocks.union([
        "fm-email-html", "fm-email-body", "a", "span", "font", "code", "strong", "em", "b", "i", "u",
        "del", "s", "thead", "tbody", "tfoot", "th", "td", "colgroup"
    ])

    static func project(_ data: Data) throws -> AttributedString {
        try Task.checkCancellation()
        let end = Data("</div></body>\n</html>".utf8)
        guard data.count <= byteLimit, String(data: data, encoding: .utf8) != nil,
              data.starts(with: "<!doctype html>".utf8), data.suffix(end.count) == end,
              let marker = data.range(of: Data(#"<body><div class="fm-email-content">"#.utf8)),
              marker.upperBound <= data.endIndex - end.count else { throw invalid }
        // Delimiters are ASCII octets, even next to combining scalars.
        let fragment = Array(data[marker.upperBound..<(data.endIndex - end.count)])
        return try projectBytes(fragment)
    }

    static func projectInline(_ manifest: InlineManifest) throws -> AttributedString {
        // Only the strictly checked document grammar can reach this path.
        var text = manifest.fragment
        for slot in manifest.slots {
            text = text.replacingOccurrences(of: "<span data-fm-slot=\"\(slot.index)\"></span>",
                                            with: " [▧ \(slot.index + 1)] ", options: .literal)
        }
        guard text.utf8.count <= byteLimit else { throw invalid }
        return try projectBytes(Array(text.utf8))
    }

    private static func projectBytes(_ fragment: [UInt8]) throws -> AttributedString {
        let parts = fragment.split(separator: 60, maxSplits: 4097, omittingEmptySubsequences: false)
        guard parts.count <= 4097 else { throw invalid }
        var layout = Layout()
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            var content = part
            if index > 0 {
                var quoted = false
                let tag = part.prefix { byte in
                    if byte == 34 { quoted.toggle() }
                    return quoted || byte != 62
                }
                guard !quoted, tag.endIndex != part.endIndex else { throw invalid }
                content = part[(tag.endIndex + 1)...]
                let closing = tag.first == 47
                let element = tag.dropFirst(closing ? 1 : 0)
                let rawName = element.prefix { $0 != 32 }
                guard (1...16).contains(rawName.count), rawName.allSatisfy({ $0 < 128 }) else { throw invalid }
                let name = String(decoding: rawName, as: UTF8.self)
                let attributes = element[rawName.endIndex...]
                if closing {
                    guard attributes.isEmpty else { throw invalid }
                    try layout.close(name)
                } else {
                    let alt = try description(attributes, image: name == "img")
                    if name == "img" {
                        if let alt { try layout.write("[▧ \(alt)]") }
                    } else if name == "br" || name == "hr" {
                        layout.separator = "\n"
                    } else {
                        try layout.open(name)
                    }
                }
            }
            if !content.isEmpty { try layout.write(entities(content)) }
        }
        try Task.checkCancellation()
        guard layout.stack.isEmpty, layout.hasText else { throw invalid }
        return layout.text
    }

    private struct Frame {
        let name: String
        let openedAt: Int
        var count = 0
        var marker: String?
    }

    private struct Layout {
        var stack: [Frame] = []
        var text = AttributedString()
        var separator = ""
        var hasText = false
        var runs = 0
        var bytes = 0

        mutating func open(_ name: String) throws {
            guard supported.contains(name), stack.count < 64 else { throw invalid }
            if blocks.contains(name) { separator = "\n" }
            var frame = Frame(name: name, openedAt: runs)
            if name == "li" {
                let lists = stack.indices.filter { stack[$0].name == "ol" || stack[$0].name == "ul" }
                guard let index = lists.last else { throw invalid }
                stack[index].count += 1
                let bullet = stack[index].name == "ol" ? "\(stack[index].count). " : "• "
                frame.marker = String(repeating: "  ", count: lists.count - 1) + bullet
            } else if name == "tr" {
                guard let parent = stack.last, ["table", "thead", "tbody", "tfoot"].contains(parent.name),
                      stack.contains(where: { $0.name == "table" }) else { throw invalid }
            } else if name == "td" || name == "th" {
                guard stack.last?.name == "tr" else { throw invalid }
                let index = stack.count - 1
                stack[index].count += 1
                // Keep empty cells and ignore inner paragraph breaks at a cell boundary.
                if stack[index].count > 1 { frame.marker = " │ " }
            }
            stack.append(frame)
        }

        mutating func close(_ name: String) throws {
            guard stack.last?.name == name else { throw invalid }
            if (name == "td" || name == "th") && stack.last?.marker != nil { try emit("") }
            stack.removeLast()
            if blocks.contains(name) { separator = "\n" }
        }

        mutating func write(_ value: String) throws {
            guard !value.unicodeScalars.contains(where: {
                $0.properties.isBidiControl ||
                ($0.properties.generalCategory == .control && $0 != "\t" && $0 != "\r" && $0 != "\n")
            }) else { throw invalid }
            if stack.contains(where: { $0.name == "pre" }) {
                try emit(value)
                return
            }
            if value.first?.isWhitespace == true && separator.isEmpty { separator = " " }
            let chunk = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !chunk.isEmpty else { return }
            try emit(chunk)
            if value.last?.isWhitespace == true { separator = " " }
        }

        mutating func emit(_ chunk: String) throws {
            var prefix = runs == 0 ? "" : separator
            var style: InlinePresentationIntent = []
            var heading: Int?
            for i in stack.indices {
                let name = stack[i].name
                switch name {
                case "strong", "b", "th": style.insert(.stronglyEmphasized)
                case "em", "i": style.insert(.emphasized)
                case "pre", "code": style.insert(.code)
                case "s", "del": style.insert(.strikethrough)
                case "blockquote" where separator == "\n": prefix += "› "
                default:
                    if let level = headings[name] {
                        heading = level
                        style.insert(.stronglyEmphasized)
                    }
                }
                if let marker = stack[i].marker {
                    // An empty first cell must not join this row to the previous one.
                    if (name == "td" || name == "th") && stack[i - 1].openedAt != runs { prefix = "" }
                    prefix += marker
                    stack[i].marker = nil
                }
            }
            bytes += prefix.utf8.count + chunk.utf8.count
            guard bytes <= byteLimit, runs < 2048 else { throw invalid }
            runs += 1
            var run = AttributedString(prefix + chunk)
            if let heading { run[ReadingHeading.self] = heading }
            if !style.isEmpty { run.inlinePresentationIntent = style }
            text.append(run)
            if !chunk.isEmpty { hasText = true }
            separator = ""
        }
    }

    // Consume all serialized attributes without keeping URLs, CSS, titles or
    // capability parameters. Only a bounded literal description can escape.
    private static func description(_ attributes: ArraySlice<UInt8>, image: Bool) throws -> String? {
        var rest = attributes
        var seen = Set<String>()
        var alt: String?
        while !rest.isEmpty {
            guard rest.first == 32 else { throw invalid }
            let key = rest.dropFirst().prefix { (97...122).contains($0) || $0 == 45 }
            guard (1...32).contains(key.count), seen.count < 32,
                  rest[key.endIndex...].starts(with: [61, 34]) else { throw invalid }
            let name = String(decoding: key, as: UTF8.self)
            guard seen.insert(name).inserted else { throw invalid }
            let value = rest[(key.endIndex + 2)...]
            guard let close = value.firstIndex(of: 34) else { throw invalid }
            if image && name == "alt" && close - value.startIndex <= 512 {
                alt = imageLabel(entities(value[..<close]))
            }
            rest = value[(close + 1)...]
        }
        return alt
    }

    private static func imageLabel(_ value: String) -> String? {
        guard value.utf8.count <= 160, value.unicodeScalars.count <= 80 else { return nil }
        var word = 0
        var hasLetter = false
        for scalar in value.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .modifierLetter:
                hasLetter = true
            case .decimalNumber, .nonspacingMark, .spacingMark: break
            default:
                guard " ,、，&'–—".unicodeScalars.contains(scalar) else { return nil }
            }
            // Exclude opaque identifiers, including bare base64url signatures.
            word = scalar.isASCII && scalar != " " ? word + 1 : 0
            guard word <= 24 else { return nil }
        }
        let words = value.split(separator: " ")
        guard hasLetter, !words.contains(where: { ["cid", "http", "https", "mailto"].contains($0.lowercased()) })
        else { return nil }
        return words.joined(separator: " ")
    }

    // Decode once, after tokenization. Escaped markup stays literal.
    private static func entities(_ source: ArraySlice<UInt8>) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        var result = ""
        var rest = source
        while let amp = rest.firstIndex(of: 38) {
            result += String(decoding: rest[..<amp], as: UTF8.self)
            rest = rest[(amp + 1)...]
            guard let end = rest.prefix(12).firstIndex(of: 59) else { result += "&"; continue }
            let key = String(decoding: rest[..<end], as: UTF8.self)
            if let value = named[key] { result += value }
            else if key.hasPrefix("#") {
                let hex = key.hasPrefix("#x") || key.hasPrefix("#X")
                guard let value = UInt32(key.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                      let scalar = Unicode.Scalar(value), value > 0 else { result += "&"; continue }
                result.unicodeScalars.append(scalar)
            } else { result += "&"; continue }
            rest = rest[(end + 1)...]
        }
        return result + String(decoding: rest, as: UTF8.self)
    }
}
#endif
