import Starling

/// Text like a channel's: prose with names, code, the odd emoji and CJK.
enum Corpus {
    static let words = [
        "the", "lead", "shipped", "a", "fix", "for", "wrapping", "`Buffer.draw`", "which", "now", "keeps", "wide",
        "characters", "whole", "✓", "done", "and", "reviewed", "by", "@designer", "before", "merging", "🚀", "into",
        "main", "日本語", "テキスト", "with", "benchmarks", "under", "their", "bars", "—", "see", "#42", "thanks!",
    ]

    /// Text in one script at a time, which the mixed corpus above could hide a cost in.
    static let japanese = ["日本語", "の", "テキスト", "を", "折り返す", "。", "漢字", "かな", "カナ", "、", "表示"]
    static let emoji = ["🧑🏽‍🚀", "🇯🇵", "❤️", "👍🏽", "👩‍💻", "🚀", "🎉", "✨"]
    static let mixed = ["hello", "界", "world", "café", "→", "日本", "✓", "naïve", "—", "ok", "ﬁle"]

    /// At least `characters` characters of `words`, counted as they're added, since counting the text each time
    /// would take seconds.
    static func text(characters: Int, of words: [String] = words, separator: String = " ") -> String {
        var text = "", count = 0
        var index = 7
        while count < characters {
            index = (index &* 1_103_515_245 &+ 12345) & 0x7fff_ffff
            let word = words[index % words.count], gap = index % 23 == 0 ? "\n" : separator
            text += word
            text += gap
            count += word.count + gap.count
        }
        return text
    }
}

/// A frame like toy's at 200 columns: a channel list down the left, a transcript of rows with avatars, names, times
/// and wrapped messages, and a status bar.
enum Frame {
    static let lines: [String] = Corpus.text(characters: 40_000).wrapped(toWidth: 150).map(String.init)
    static let wash = Style(background: .rgb(36, 36, 44))
    static let border = Style(foreground: .rgb(70, 70, 82))
    static let name = Style(foreground: .rgb(245, 166, 35), attributes: .bold)
    static let dim = Style(foreground: .rgb(140, 140, 150))
    static let body = Style.plain
    static let avatars = [Color.rgb(109, 40, 217), .rgb(15, 118, 110), .rgb(190, 24, 93), .rgb(37, 99, 235)]

    static func draw(on buffer: Buffer, scrolledTo offset: Int) {
        let size = buffer.size
        buffer.clear()
        buffer.fill(Rect(column: 0, row: 0, columns: 30, rows: size.rows - 1), style: wash)
        for row in 0..<(size.rows - 1) {
            buffer.draw(row % 3 == 0 ? "•" : " ", at: Point(column: 1, row: row), style: wash.foreground(.rgb(59, 130, 246)))
            buffer.draw("channel-\((row + offset / 8) % 97)", at: Point(column: 3, row: row), style: wash)
            buffer.draw("│", at: Point(column: 30, row: row), style: border)
            let line = (row + offset) % lines.count
            if line % 4 == 0 {
                buffer.draw(" L ", at: Point(column: 32, row: row), style: Style(foreground: .rgb(255, 255, 255),
                                                                                background: avatars[line % 4]))
                let end = buffer.draw("Lead", at: Point(column: 36, row: row), style: name)
                buffer.draw("→ Designer · 2:41 PM", at: Point(column: end + 1, row: row), style: dim)
            } else {
                buffer.draw(lines[line], at: Point(column: 36, row: row), style: body,
                            clip: Rect(column: 31, row: 0, columns: size.columns - 31, rows: size.rows))
            }
        }
        buffer.draw(" live · 3 servers · ⌃K palette  ? keys", at: Point(column: 0, row: size.rows - 1), style: dim)
    }

    /// A presence line whose 40 cells of text take a sweep of lighter ink, one step a frame.
    static func shimmer(on buffer: Buffer, phase: Int) {
        let text = Array("2 agents are working · wiring the form…")
        for (index, character) in text.enumerated() {
            let distance = abs(index - phase % 60)
            let level = UInt8(150 + max(0, 90 - distance * 15))
            buffer.draw(String(character), at: Point(column: 36 + index, row: 57),
                        style: Style(foreground: .rgb(level, level, level)))
        }
    }

    /// The bytes one frame writes after `change`.
    static func bytes(of change: () -> Void, on buffer: Buffer, renderer: inout Renderer) -> Int {
        change()
        var output: [UInt8] = []
        renderer.render(buffer, into: &output)
        return output.count
    }
}
