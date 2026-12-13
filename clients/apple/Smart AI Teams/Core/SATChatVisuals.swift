import Foundation

/// Static, read-only `sat-openui-pilot-v1` contract. Model text is data, never code.
enum SATChatVisuals {
    static let responseFormat = "sat-openui-pilot-v1"
    static let maxCharacters = 16_000

    struct Row: Equatable { let label: String; let value: Double }
    struct Series: Equatable { let label: String; let values: [Double] }
    struct Metric: Equatable {
        let label: String; let value: String; let change: String; let detail: String
        let sentiment: String; let trend: [Double]
    }
    struct Location: Equatable {
        let label: String; let latitude: Double; let longitude: Double; let detail: String
    }
    enum Content: Equatable {
        case bars(String, [Row]), line(String, [String], [Series]), pie(String, [Row])
        case table([String], [[String]]), plan([String]), metrics([Metric]), map([Location])
    }
    struct Visual: Equatable { let title: String; let content: Content }
    struct Program: Equatable { let title: String; let views: [Visual] }
    enum Failure: String, Error { case invalid, unsupported, tooLarge, tooComplex, incomplete }
    enum Result: Equatable { case ready(Program), waiting, failed(Failure) }
    enum Segment: Equatable { case markdown(String), visual(String, closed: Bool) }

    /// Same whole-program framing boundary as web's bareOpenUiReply. A valid
    /// root followed by prose is ordinary text, never one failed visual.
    private static func isBareVisual(_ text: String, streaming: Bool) -> Bool {
        let compactPrefix = text.prefix(40).filter { !$0.isWhitespace }
        if streaming, "root=SatAnswer(".hasPrefix(compactPrefix) { return true }
        guard text.range(of: #"^root\s*=\s*SatAnswer\s*\("#, options: .regularExpression) != nil else { return false }
        if text.utf16.count > maxCharacters { return true }
        var stack: [Character] = [], quote: Character?, escaped = false, started = false
        for index in text.indices {
            let char = text[index]
            if escaped { escaped = false; continue }
            if let active = quote {
                if char == "\\" { escaped = true } else if char == active { quote = nil }
                continue
            }
            if char == "\"" || char == "'" { quote = char; continue }
            if char == "(" || char == "[" || char == "{" {
                started = true; stack.append(char)
                if stack.count > 24 { return true }
            } else if ")]}".contains(char), started {
                let expected: Character = char == ")" ? "(" : char == "]" ? "[" : "{"
                guard stack.popLast() == expected else { return true }
                if stack.isEmpty {
                    return text[text.index(after: index)...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
            }
        }
        return true
    }

    private static func unquotedLine(_ line: String) -> (body: String, quoted: Bool) {
        var cursor = line.startIndex, containers = 0
        // Consume prefixes by index once, without repeatedly trimming/copying
        // the remaining line. A tab-indented line stays ordinary Markdown.
        while cursor < line.endIndex && containers < 24 {
            var probe = cursor, spaces = 0
            while probe < line.endIndex && line[probe] == " " && spaces < 3 {
                probe = line.index(after: probe); spaces += 1
            }
            guard probe < line.endIndex, line[probe] == ">" else { break }
            cursor = line.index(after: probe)
            if cursor < line.endIndex, line[cursor] == " " { cursor = line.index(after: cursor) }
            containers += 1
        }
        return (String(line[cursor...]), containers > 0)
    }

    static func parse(_ source: String, streaming: Bool = false) -> Result {
        // Count UTF-16 like the web contract before allocating parser tokens.
        guard source.utf16.count <= maxCharacters else { return .failed(.tooLarge) }
        guard !source.contains("```"), !source.contains("]]>") else { return .failed(.unsupported) }
        do {
            var parser = Parser(source)
            let value = try parser.program()
            return .ready(try program(value))
        } catch let failure as Failure {
            return streaming && failure != .tooLarge && failure != .tooComplex ? .waiting : .failed(failure)
        } catch { return streaming ? .waiting : .failed(.invalid) }
    }

    /// Keep prose and existing native rich content. Consume only tagged fences;
    /// ordinary code fences protect examples from accidental visual execution.
    static func segments(_ text: String, streaming: Bool) -> [Segment] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && isBareVisual(trimmed, streaming: streaming) {
            // Bare replies have no fence to establish completion. Match web:
            // keep their source private until the run is terminal.
            return [.visual(streaming ? "" : trimmed, closed: !streaming)]
        }
        var result: [Segment] = [], markdown = "", code = ""
        var fence: (marker: Character, count: Int, visual: Bool, quoted: Bool)?
        func flush() {
            if !markdown.isEmpty { result.append(.markdown(markdown)); markdown = "" }
        }
        for line in text.components(separatedBy: "\n") {
            let (body, quoted) = unquotedLine(line)
            let indentation = body.prefix(while: { $0 == " " }).count
            let candidate = String(body.dropFirst(min(indentation, 3)))
            let marker = candidate.first
            let count = candidate.prefix(while: { $0 == marker }).count
            let isMarker = (marker == "`" || marker == "~") && count >= 3 && indentation <= 3
            if let current = fence {
                let tail = candidate.dropFirst(count).trimmingCharacters(in: .whitespacesAndNewlines)
                if isMarker, marker == current.marker, count >= current.count, tail.isEmpty, quoted == current.quoted {
                    if current.visual { result.append(.visual(code, closed: true)); code = "" }
                    else { markdown += line + "\n" }
                    fence = nil
                } else if current.visual { code += body + "\n" }
                else { markdown += line + "\n" }
            } else if isMarker {
                let language = candidate.dropFirst(count).trimmingCharacters(in: .whitespacesAndNewlines)
                let visual = language == "openui" || language == "openui-lang"
                if visual { flush() } else { markdown += line + "\n" }
                fence = (marker!, count, visual, quoted)
            } else { markdown += line + "\n" }
        }
        if fence?.visual == true { result.append(.visual(code, closed: false)) }
        flush()
        return result
    }

    // The grammar intentionally excludes refs, bindings, functions, comments,
    // aliases, property access and side effects. No vendor evaluator is needed.
    private indirect enum Value {
        case string(String), number(Double), array([Value]), object([String: Value]), call(String, [Value])
    }
    private struct Parser {
        let chars: [Unicode.Scalar]
        var index = 0, nodes = 0
        init(_ text: String) { chars = Array(text.unicodeScalars) }
        mutating func whitespace() { while index < chars.count && CharacterSet.whitespacesAndNewlines.contains(chars[index]) { index += 1 } }
        mutating func take(_ c: Unicode.Scalar) -> Bool { whitespace(); if index < chars.count && chars[index] == c { index += 1; return true }; return false }
        mutating func require(_ c: Unicode.Scalar) throws { guard take(c) else { throw index == chars.count ? Failure.incomplete : .invalid } }
        mutating func identifier() throws -> String {
            whitespace(); let start = index
            while index < chars.count && (CharacterSet.letters.contains(chars[index]) || CharacterSet.decimalDigits.contains(chars[index]) || chars[index] == "_") { index += 1 }
            guard start != index else { throw Failure.invalid }
            return String(String.UnicodeScalarView(chars[start..<index]))
        }
        mutating func program() throws -> Value {
            guard try identifier() == "root" else { throw Failure.unsupported }
            try require("="); let value = try parseValue(depth: 0)
            _ = take(";"); whitespace()
            guard index == chars.count else { throw Failure.unsupported }
            return value
        }
        mutating func parseValue(depth: Int) throws -> Value {
            nodes += 1
            guard depth <= 24, nodes <= 512 else { throw Failure.tooComplex }
            whitespace(); guard index < chars.count else { throw Failure.incomplete }
            if chars[index] == "\"" || chars[index] == "'" { return .string(try string()) }
            if take("[") { return .array(try list(end: "]", depth: depth)) }
            if take("{") {
                var object: [String: Value] = [:]
                if take("}") { return .object(object) }
                repeat {
                    whitespace(); guard index < chars.count else { throw Failure.incomplete }
                    let key = chars[index] == "\"" || chars[index] == "'" ? try string() : try identifier()
                    guard object[key] == nil else { throw Failure.invalid }
                    try require(":"); object[key] = try parseValue(depth: depth + 1)
                    if take("}") { return .object(object) }
                    try require(",")
                } while true
            }
            if chars[index] == "-" || chars[index] == "+" || (48...57).contains(chars[index].value) {
                let start = index
                while index < chars.count && "0123456789eE+-.".unicodeScalars.contains(chars[index]) { index += 1 }
                let token = String(String.UnicodeScalarView(chars[start..<index]))
                guard token.range(of: #"^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil,
                      let number = Double(token), number.isFinite else { throw Failure.invalid }
                return .number(number)
            }
            let name = try identifier()
            guard ["SatAnswer", "SatChart", "SatTable", "SatPlan", "SatLineChart", "SatPieChart", "SatMetrics", "SatMap"].contains(name) else { throw Failure.unsupported }
            try require("(")
            return .call(name, try list(end: ")", depth: depth))
        }
        mutating func list(end: Unicode.Scalar, depth: Int) throws -> [Value] {
            var values: [Value] = []
            if take(end) { return values }
            repeat {
                values.append(try parseValue(depth: depth + 1))
                if take(end) { return values }
                try require(",")
            } while true
        }
        mutating func string() throws -> String {
            let quote = chars[index]; index += 1; var output = ""
            while index < chars.count {
                let char = chars[index]; index += 1
                if char == quote { return output }
                guard char.value >= 32 else { throw Failure.invalid }
                if char != "\\" { output.unicodeScalars.append(char); continue }
                guard index < chars.count else { throw Failure.incomplete }
                let escape = chars[index]; index += 1
                switch escape {
                case "\"", "'", "\\", "/": output.unicodeScalars.append(escape)
                case "n": output += "\n"
                case "r": output += "\r"
                case "t": output += "\t"
                case "b": output += "\u{8}"
                case "f": output += "\u{c}"
                case "u":
                    guard index + 4 <= chars.count else { throw Failure.incomplete }
                    var sequence = "\\u" + String(String.UnicodeScalarView(chars[index..<index+4])); index += 4
                    // JSON decoding handles paired UTF-16 surrogates correctly.
                    if let first = UInt16(String(sequence.dropFirst(2)), radix: 16), (0xD800...0xDBFF).contains(first),
                       index + 6 <= chars.count, chars[index] == "\\", chars[index+1] == "u" {
                        sequence += String(String.UnicodeScalarView(chars[index..<index+6])); index += 6
                    }
                    guard let data = ("\"" + sequence + "\"").data(using: .utf8), let decoded = try? JSONDecoder().decode(String.self, from: data) else { throw Failure.invalid }
                    output += decoded
                default: throw Failure.unsupported
                }
            }
            throw Failure.incomplete
        }
    }
    private static func string(_ value: Value, min: Int = 0, max: Int) throws -> String {
        guard case .string(let text) = value, (min...max).contains(text.utf16.count) else { throw Failure.invalid }; return text
    }
    private static func array(_ value: Value, min: Int = 1, max: Int) throws -> [Value] {
        guard case .array(let values) = value, (min...max).contains(values.count) else { throw Failure.invalid }; return values
    }
    private static func number(_ value: Value, min: Double = -1e12, max: Double = 1e12) throws -> Double {
        guard case .number(let n) = value, n.isFinite, (min...max).contains(n) else { throw Failure.invalid }; return n
    }
    private static func object(_ value: Value, keys: Set<String>) throws -> [String: Value] {
        guard case .object(let values) = value, Set(values.keys) == keys else { throw Failure.invalid }; return values
    }
    private static func rows(_ value: Value, max: Int) throws -> [Row] {
        try array(value, max: max).map { value in
            let row = try object(value, keys: ["label", "value"])
            return Row(label: try string(row["label"]!, min: 1, max: 80), value: try number(row["value"]!, min: 0))
        }
    }
    private static func program(_ value: Value) throws -> Program {
        guard case .call("SatAnswer", let args) = value, args.count == 2 else { throw Failure.unsupported }
        return Program(title: try string(args[0], min: 1, max: 120), views: try array(args[1], max: 4).map(visual))
    }
    private static func visual(_ value: Value) throws -> Visual {
        guard case .call(let name, let args) = value else { throw Failure.unsupported }
        let counts = ["SatChart": 3, "SatTable": 3, "SatPlan": 2, "SatLineChart": 4, "SatPieChart": 3, "SatMetrics": 2, "SatMap": 2]
        guard args.count == counts[name] else { throw Failure.unsupported }
        let title = try string(args[0], min: 1, max: 120)
        let content: Content
        switch name {
        case "SatChart": content = .bars(try string(args[1], max: 30), try rows(args[2], max: 12))
        case "SatPieChart": content = .pie(try string(args[1], max: 30), try rows(args[2], max: 8))
        case "SatPlan": content = .plan(try array(args[1], max: 8).map { try string($0, min: 1, max: 180) })
        case "SatTable":
            let columns = try array(args[1], max: 6).map { try string($0, min: 1, max: 60) }
            let values = try array(args[2], max: 20).map { try array($0, min: 0, max: 6).map { try string($0, max: 160) } }
            guard values.allSatisfy({ $0.count == columns.count }) else { throw Failure.invalid }
            content = .table(columns, values)
        case "SatLineChart":
            let labels = try array(args[2], max: 24).map { try string($0, min: 1, max: 40) }
            let series = try array(args[3], max: 4).map { value in
                let row = try object(value, keys: ["label", "values"])
                let numbers = try array(row["values"]!, max: 24).map { try number($0) }
                guard numbers.count == labels.count else { throw Failure.invalid }
                return Series(label: try string(row["label"]!, min: 1, max: 60), values: numbers)
            }
            content = .line(try string(args[1], max: 30), labels, series)
        case "SatMetrics":
            content = .metrics(try array(args[1], max: 6).map { value in
                let c = try object(value, keys: ["label", "value", "change", "detail", "sentiment", "trend"])
                let sentiment = try string(c["sentiment"]!, max: 8)
                guard ["positive", "negative", "neutral"].contains(sentiment) else { throw Failure.invalid }
                return Metric(label: try string(c["label"]!, min: 1, max: 60), value: try string(c["value"]!, min: 1, max: 60), change: try string(c["change"]!, max: 60), detail: try string(c["detail"]!, max: 120), sentiment: sentiment, trend: try array(c["trend"]!, min: 0, max: 12).map { try number($0) })
            })
        case "SatMap":
            content = .map(try array(args[1], max: 24).map { value in
                let c = try object(value, keys: ["label", "latitude", "longitude", "detail"])
                return Location(label: try string(c["label"]!, min: 1, max: 80), latitude: try number(c["latitude"]!, min: -90, max: 90), longitude: try number(c["longitude"]!, min: -180, max: 180), detail: try string(c["detail"]!, max: 120))
            })
        default: throw Failure.unsupported
        }
        return Visual(title: title, content: content)
    }
}
