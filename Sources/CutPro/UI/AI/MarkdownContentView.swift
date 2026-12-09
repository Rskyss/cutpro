import AppKit
import SwiftUI

/// 原生轻量 Markdown 块级渲染视图（零第三方依赖，兼容流式逐字输出与自由划词选择）
struct MarkdownContentView: View {
    let markdown: String
    let accentColor: Color

    var body: some View {
        let blocks = MarkdownBlockParser.parse(markdown)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineMarkdownText(text, baseSize: headingSize(for: level), weight: .bold, color: .white)
                .padding(.top, level <= 2 ? 4 : 2)

        case .paragraph(let text):
            inlineMarkdownText(text, baseSize: 13.2, weight: .regular, color: .white.opacity(0.92))
                .lineSpacing(4.5)

        case .bulletItem(let indentLevel, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(indentLevel > 0 ? "◦" : "•")
                    .font(.system(size: indentLevel > 0 ? 12 : 13, weight: .bold))
                    .foregroundColor(indentLevel > 0 ? .white.opacity(0.55) : accentColor.opacity(0.95))
                    .frame(width: 11, alignment: .center)
                inlineMarkdownText(text, baseSize: 13.2, weight: .regular, color: .white.opacity(0.92))
                    .lineSpacing(4.2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(min(indentLevel, 3)) * 16)

        case .orderedItem(let indentLevel, let number, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number).")
                    .font(.system(size: 12.8, weight: .semibold, design: .rounded))
                    .foregroundColor(accentColor.opacity(0.95))
                    .frame(minWidth: 16, alignment: .trailing)
                inlineMarkdownText(text, baseSize: 13.2, weight: .regular, color: .white.opacity(0.92))
                    .lineSpacing(4.2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(min(indentLevel, 3)) * 16)

        case .quote(let text):
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(accentColor.opacity(0.75))
                    .frame(width: 3)
                inlineMarkdownText(text, baseSize: 12.8, weight: .regular, color: .white.opacity(0.78))
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .background(Color.white.opacity(0.04))
            .cornerRadius(6)

        case .codeBlock(let language, let code):
            VStack(alignment: .leading, spacing: 0) {
                if !language.isEmpty {
                    HStack {
                        Text(language)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.52))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.05))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.white.opacity(0.90))
                        .lineSpacing(3.5)
                        .padding(10)
                }
            }
            .background(Color.black.opacity(0.38))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.10), lineWidth: 0.8))
            .cornerRadius(8)

        case .table(let headers, let rows):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { idx, cell in
                        inlineMarkdownText(cell, baseSize: 12, weight: .semibold, color: .white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                        if idx < headers.count - 1 {
                            Divider().overlay(Color.white.opacity(0.10))
                        }
                    }
                }
                .background(Color.white.opacity(0.07))

                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    Divider().overlay(Color.white.opacity(0.08))
                    HStack(spacing: 0) {
                        ForEach(0..<headers.count, id: \.self) { cIdx in
                            let val = cIdx < row.count ? row[cIdx] : ""
                            inlineMarkdownText(val, baseSize: 12, weight: .regular, color: .white.opacity(0.88))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                            if cIdx < headers.count - 1 {
                                Divider().overlay(Color.white.opacity(0.08))
                            }
                        }
                    }
                    .background(rIdx % 2 == 1 ? Color.white.opacity(0.025) : Color.clear)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 0.8))
            .cornerRadius(8)

        case .divider:
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 1)
                .padding(.vertical, 3)
        }
    }

    private func headingSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return 16
        case 2: return 14.8
        default: return 13.8
        }
    }

    /// 原生行内富文本解析：100% 免疫 CommonMark 在中文全角标点/括号/百分号旁漏渲染 `**` 的坑
    private func inlineMarkdownText(_ raw: String, baseSize: CGFloat, weight: Font.Weight, color: Color) -> Text {
        var result = AttributedString()
        let chars = Array(raw)
        let n = chars.count
        var i = 0
        var plainBuf = ""

        func flushPlain() {
            guard !plainBuf.isEmpty else { return }
            var seg = AttributedString(plainBuf)
            seg.font = .system(size: baseSize, weight: weight)
            seg.foregroundColor = color
            result.append(seg)
            plainBuf.removeAll(keepingCapacity: true)
        }

        while i < n {
            // 1. **粗体** 或 __粗体__（兼容中文标点紧贴，未闭合的流式尾部自动隐藏星号）
            if i + 1 < n, (chars[i] == "*" && chars[i + 1] == "*") || (chars[i] == "_" && chars[i + 1] == "_") {
                let marker = chars[i]
                var closeIdx: Int? = nil
                var j = i + 2
                while j + 1 < n {
                    if chars[j] == marker && chars[j + 1] == marker {
                        closeIdx = j
                        break
                    }
                    j += 1
                }
                if let end = closeIdx {
                    flushPlain()
                    let inner = String(chars[(i + 2)..<end])
                    var seg = AttributedString(inner)
                    seg.font = .system(size: baseSize, weight: .semibold)
                    seg.foregroundColor = .white
                    result.append(seg)
                    i = end + 2
                    continue
                } else {
                    // 流式输出末尾尚未闭合的 `**`，先隐藏符号不露丑
                    i += 2
                    continue
                }
            }

            // 2. `行内代码`
            if chars[i] == "`" {
                var closeIdx: Int? = nil
                var j = i + 1
                while j < n {
                    if chars[j] == "`" {
                        closeIdx = j
                        break
                    }
                    j += 1
                }
                if let end = closeIdx, end > i + 1 {
                    flushPlain()
                    let inner = String(chars[(i + 1)..<end])
                    var seg = AttributedString(" \(inner) ")
                    seg.font = .system(size: max(11.5, baseSize - 0.8), design: .monospaced)
                    seg.foregroundColor = Color(nsColor: NSColor(srgbRed: 0xE0/255, green: 0xE7/255, blue: 0xFF/255, alpha: 1))
                    seg.backgroundColor = Color.white.opacity(0.12)
                    result.append(seg)
                    i = end + 1
                    continue
                }
            }

            // 3. ~~删除线~~
            if i + 1 < n, chars[i] == "~" && chars[i + 1] == "~" {
                var closeIdx: Int? = nil
                var j = i + 2
                while j + 1 < n {
                    if chars[j] == "~" && chars[j + 1] == "~" {
                        closeIdx = j
                        break
                    }
                    j += 1
                }
                if let end = closeIdx, end > i + 2 {
                    flushPlain()
                    let inner = String(chars[(i + 2)..<end])
                    var seg = AttributedString(inner)
                    seg.font = .system(size: baseSize, weight: weight)
                    seg.foregroundColor = color.opacity(0.65)
                    seg.strikethroughStyle = .single
                    result.append(seg)
                    i = end + 2
                    continue
                }
            }

            // 4. [链接文字](https://...)
            if chars[i] == "[" {
                if let closeBracket = chars[(i + 1)...].firstIndex(of: "]"),
                   closeBracket + 1 < n, chars[closeBracket + 1] == "(",
                   let closeParen = chars[(closeBracket + 2)...].firstIndex(of: ")") {
                    let label = String(chars[(i + 1)..<closeBracket])
                    let urlStr = String(chars[(closeBracket + 2)..<closeParen])
                    if !label.isEmpty, let url = URL(string: urlStr) {
                        flushPlain()
                        var seg = AttributedString(label)
                        seg.font = .system(size: baseSize, weight: .medium)
                        seg.foregroundColor = accentColor
                        seg.underlineStyle = .single
                        seg.link = url
                        result.append(seg)
                        i = closeParen + 1
                        continue
                    }
                }
            }

            plainBuf.append(chars[i])
            i += 1
        }

        flushPlain()
        return Text(result)
    }
}

/// Markdown 块级结构定义
enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case bulletItem(indentLevel: Int, text: String)
    case orderedItem(indentLevel: Int, number: String, text: String)
    case quote(text: String)
    case codeBlock(language: String, code: String)
    case table(headers: [String], rows: [[String]])
    case divider
}

/// 轻量级、流式安全的 Markdown 块级解析器
enum MarkdownBlockParser {
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraphBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(text: joined))
            }
            paragraphBuffer.removeAll()
        }

        var idx = 0
        while idx < lines.count {
            let rawLine = lines[idx]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            // 1. 围栏代码块 ```
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count {
                    if lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        idx += 1
                        break
                    }
                    codeLines.append(lines[idx])
                    idx += 1
                }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. 空行：切分段落
            if trimmed.isEmpty {
                flushParagraph()
                idx += 1
                continue
            }

            // 3. 分割线 --- / *** / ___
            if isHorizontalRule(trimmed) {
                flushParagraph()
                blocks.append(.divider)
                idx += 1
                continue
            }

            // 4. 标题 # ~ ####
            if let (level, title) = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: level, text: title))
                idx += 1
                continue
            }

            // 5. 表格（当前行含 |，下一行是 |---|---| 分隔行）
            if trimmed.contains("|"), idx + 1 < lines.count, isTableSeparator(lines[idx + 1]) {
                flushParagraph()
                let headers = splitTableRow(trimmed)
                idx += 2
                var rows: [[String]] = []
                while idx < lines.count {
                    let rowTrimmed = lines[idx].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
                    rows.append(splitTableRow(rowTrimmed))
                    idx += 1
                }
                if !headers.isEmpty {
                    blocks.append(.table(headers: headers, rows: rows))
                }
                continue
            }

            // 6. 引用块 >
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while idx < lines.count {
                    let qt = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    quoteLines.append(String(qt.dropFirst()).trimmingCharacters(in: .whitespaces))
                    idx += 1
                }
                blocks.append(.quote(text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 7. 无序列表 * / - / + / •（保留真实缩进层级）
            if let (indent, itemText) = parseBullet(rawLine) {
                flushParagraph()
                var fullText = itemText
                idx += 1
                // 合并紧随其后的续行（既不是新列表也不是空行/标题/代码块）
                while idx < lines.count {
                    let nextRaw = lines[idx]
                    let nextTrim = nextRaw.trimmingCharacters(in: .whitespaces)
                    if nextTrim.isEmpty || nextTrim.hasPrefix("```") || nextTrim.hasPrefix(">") ||
                        isHorizontalRule(nextTrim) || parseHeading(nextTrim) != nil ||
                        parseBullet(nextRaw) != nil || parseOrdered(nextRaw) != nil {
                        break
                    }
                    fullText += "\n" + nextTrim
                    idx += 1
                }
                blocks.append(.bulletItem(indentLevel: indent, text: fullText))
                continue
            }

            // 8. 有序列表 1. / 2.
            if let (indent, num, itemText) = parseOrdered(rawLine) {
                flushParagraph()
                var fullText = itemText
                idx += 1
                while idx < lines.count {
                    let nextRaw = lines[idx]
                    let nextTrim = nextRaw.trimmingCharacters(in: .whitespaces)
                    if nextTrim.isEmpty || nextTrim.hasPrefix("```") || nextTrim.hasPrefix(">") ||
                        isHorizontalRule(nextTrim) || parseHeading(nextTrim) != nil ||
                        parseBullet(nextRaw) != nil || parseOrdered(nextRaw) != nil {
                        break
                    }
                    fullText += "\n" + nextTrim
                    idx += 1
                }
                blocks.append(.orderedItem(indentLevel: indent, number: num, text: fullText))
                continue
            }

            // 9. 普通段落文本
            paragraphBuffer.append(trimmed)
            idx += 1
        }

        flushParagraph()
        return blocks
    }

    private static func leadingSpaces(in line: String) -> Int {
        var spaces = 0
        for ch in line {
            if ch == " " { spaces += 1 }
            else if ch == "\t" { spaces += 4 }
            else { break }
        }
        return spaces
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let content = String(rest).trimmingCharacters(in: .whitespaces)
        return content.isEmpty ? nil : (hashes, content)
    }

    private static func parseBullet(_ rawLine: String) -> (Int, String)? {
        let spaces = leadingSpaces(in: rawLine)
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        for prefix in ["- ", "* ", "+ ", "• "] {
            if trimmed.hasPrefix(prefix) {
                let text = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                let level = spaces >= 2 ? max(1, spaces / 2) : 0
                return (level, text)
            }
        }
        return nil
    }

    private static func parseOrdered(_ rawLine: String) -> (Int, String, String)? {
        let spaces = leadingSpaces(in: rawLine)
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        guard let dotIdx = trimmed.firstIndex(of: "."), dotIdx > trimmed.startIndex else { return nil }
        let numPart = String(trimmed[..<dotIdx])
        guard numPart.allSatisfy(\.isNumber) else { return nil }
        let afterDot = trimmed.index(after: dotIdx)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        let text = String(trimmed[trimmed.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
        let level = spaces >= 2 ? max(1, spaces / 2) : 0
        return (level, numPart, text)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// 将 Markdown 清洗为适合直接粘贴到微信 / 飞书 / 文档中的干净纯文本
enum MarkdownTextCleaner {
    static func toCleanPlainText(_ markdown: String) -> String {
        let blocks = MarkdownBlockParser.parse(markdown)
        var out: [String] = []

        for block in blocks {
            switch block {
            case .heading(_, let text):
                out.append(stripInlineMarkers(text))
            case .paragraph(let text):
                out.append(stripInlineMarkers(text))
            case .bulletItem(let indent, let text):
                let pad = String(repeating: "  ", count: min(indent, 3))
                out.append("\(pad)• \(stripInlineMarkers(text))")
            case .orderedItem(let indent, let num, let text):
                let pad = String(repeating: "  ", count: min(indent, 3))
                out.append("\(pad)\(num). \(stripInlineMarkers(text))")
            case .quote(let text):
                out.append(stripInlineMarkers(text))
            case .codeBlock(_, let code):
                out.append(code)
            case .table(let headers, let rows):
                out.append(headers.map(stripInlineMarkers).joined(separator: " | "))
                for row in rows {
                    out.append(row.map(stripInlineMarkers).joined(separator: " | "))
                }
            case .divider:
                out.append("──────────")
            }
        }
        return out.joined(separator: "\n")
    }

    static func stripInlineMarkers(_ raw: String) -> String {
        var s = raw
        // 将 [文本](链接) 转为 文本 (链接)
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\(([^)]+)\)"#, with: "$1 ($2)", options: .regularExpression)
        // 去掉 **粗体**、__粗体__、~~删除线~~、`行内代码`
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        s = s.replacingOccurrences(of: "~~", with: "")
        s = s.replacingOccurrences(of: "`", with: "")
        // 去掉成对单星号斜体（保留数学乘号等独立星号）
        s = s.replacingOccurrences(of: #"(?<!\*)\*([^*\n]+)\*(?!\*)"#, with: "$1", options: .regularExpression)
        return s
    }
}
