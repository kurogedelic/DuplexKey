// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct DuplexTextEdit: Equatable {
    public let deleteBackwardCount: Int
    public let insertText: String

    public init(deleteBackwardCount: Int, insertText: String) {
        self.deleteBackwardCount = deleteBackwardCount
        self.insertText = insertText
    }

    public var isEmpty: Bool {
        deleteBackwardCount == 0 && insertText.isEmpty
    }
}

public final class DuplexStroke {
    public var token: String
    public internal(set) var isDone: Bool = false

    public init(token: String) {
        self.token = token
    }
}

public enum DuplexKeyEngine {
    public static let rows: [String] = [
        "あいうえお",
        "かきくけこ",
        "さしすせそ",
        "たちつてと",
        "なにぬねの",
        "はひふへほ",
        "まみむめも",
        "や「ゆ」よ",
        "らりるれろ",
        "゛",
        "わをんー〜",
        "、。？！…"
    ]

    public static let actionLabels: [String] = ["⌫", "空白", "改行"]

    public static let keyLabels: [String] = rows.map { String($0.first!) } + actionLabels

    public static let defaultFlickRadius: Double = 16.0

    public static let cycles: [[Character]] = [
        "あぁ", "いぃ", "うぅゔ", "えぇ", "おぉ",
        "やゃ", "ゆゅ", "よょ", "つっづ", "わゎ",
        "かが", "きぎ", "くぐ", "けげ", "こご",
        "さざ", "しじ", "すず", "せぜ", "そぞ",
        "ただ", "ちぢ", "てで", "とど",
        "はばぱ", "ひびぴ", "ふぶぷ", "へべぺ", "ほぼぽ"
    ].map { Array($0) }

    private static let rowCharacters: [[Character]] = rows.map { Array($0) }

    private static let cycleLookup: [Character: Character] = {
        var table: [Character: Character] = [:]
        for group in cycles where !group.isEmpty {
            for idx in group.indices {
                table[group[idx]] = group[(idx + 1) % group.count]
            }
        }
        return table
    }()

    public static func initialToken(forKeyIndex index: Int) -> String {
        switch index {
        case 0..<rows.count:
            return String(rowCharacters[index][0])
        case 12:
            return "⌫"
        case 13:
            return " "
        case 14:
            return "\n"
        default:
            return ""
        }
    }

    public static func flick(rowIndex: Int, dx: Double, dy: Double, radius: Double = defaultFlickRadius) -> String {
        guard rowIndex >= 0, rowIndex < rowCharacters.count else {
            return ""
        }
        let row = rowCharacters[rowIndex]
        let direction: Int
        if hypot(dx, dy) < radius {
            direction = 0
        } else if abs(dx) > abs(dy) {
            direction = dx < 0 ? 1 : 3
        } else {
            direction = dy < 0 ? 2 : 4
        }
        return String(direction < row.count ? row[direction] : row[0])
    }

    public static func cycleNext(for character: Character) -> Character? {
        cycleLookup[character]
    }

    public static func apply(_ text: String, token: String) -> String {
        if token.isEmpty {
            return text
        }
        if token == "⌫" {
            return text.isEmpty ? text : String(text.dropLast())
        }
        if token != "゛" {
            return text + token
        }
        guard let last = text.last, let next = cycleNext(for: last) else {
            return text
        }
        return String(text.dropLast()) + String(next)
    }

    public static func computeEdit(contextBeforeInput: String, tokens: [String]) -> DuplexTextEdit {
        guard !tokens.isEmpty else {
            return DuplexTextEdit(deleteBackwardCount: 0, insertText: "")
        }
        let windowSize = max(tokens.count + 1, 16)
        let before = Array(contextBeforeInput.suffix(windowSize))
        var buffer = before
        var untouchedPrefix = before.count
        var extraLeadingDeletes = 0

        for token in tokens {
            if token.isEmpty {
                continue
            }
            if token == "⌫" {
                if buffer.isEmpty {
                    extraLeadingDeletes += 1
                } else {
                    buffer.removeLast()
                    untouchedPrefix = min(untouchedPrefix, buffer.count)
                }
            } else if token == "゛" {
                if let last = buffer.last, let next = cycleNext(for: last) {
                    buffer[buffer.count - 1] = next
                    untouchedPrefix = min(untouchedPrefix, buffer.count - 1)
                }
            } else {
                buffer.append(contentsOf: token)
            }
        }

        let deleteCount = extraLeadingDeletes + (before.count - untouchedPrefix)
        let insertText = String(buffer.dropFirst(untouchedPrefix))
        return DuplexTextEdit(deleteBackwardCount: deleteCount, insertText: insertText)
    }
}

/// Completed strokes may preview immediately but commit in contact order.
public final class DuplexStream {
    public private(set) var pending: [DuplexStroke] = []
    public private(set) var value: String = ""

    public init() {}

    public func begin(_ stroke: DuplexStroke) {
        pending.append(stroke)
    }

    @discardableResult
    public func finish(_ stroke: DuplexStroke, cancel: Bool = false) -> [String] {
        stroke.isDone = true
        if cancel {
            stroke.token = ""
        }
        var committed: [String] = []
        while let first = pending.first, first.isDone {
            pending.removeFirst()
            value = DuplexKeyEngine.apply(value, token: first.token)
            if !first.token.isEmpty {
                committed.append(first.token)
            }
        }
        return committed
    }

    public func preview() -> String {
        pending.reduce(value) { DuplexKeyEngine.apply($0, token: $1.token) }
    }

    public func pendingPreview(contextBeforeInput: String) -> String {
        guard !pending.isEmpty else { return "" }
        let edit = DuplexKeyEngine.computeEdit(
            contextBeforeInput: contextBeforeInput,
            tokens: pending.map { $0.token }
        )
        return edit.insertText
    }

    public func reset() {
        pending.removeAll()
        value = ""
    }
}

/// Five columns. The return key occupies the last two cells on the right.
enum KanaGrid {
    static let slots = [1, 2, 3, 6, 7, 8, 11, 12, 13, 16, 17, 18, 4, 9, 14, 0, 5, 10, 15]
    static let modes = ["☆123", "ABC", "あいう", "☺︎"]
    static let letters = ["@/_:~","abc","def","ghi","jkl","mno","pqrs","tuv","wxyz","⇧","'\"-",".,?!"]
    static let digits = ["1☆♪→","2¥$€","3%#&","4○●◎","5+×÷","6<=>","7「」","8〒々","9()","*+−","0〜ー",".,?!"]
    static let faces = ["😀😃😄😁😆","😂🤣🥲😅😇","☺️😊🥰😍😘","😎🤔🧐😶🙃","😌😔🥺😭😢","😮😳😱😨😡","👍👎👌🙏👏","❤️🧡💛💚💙","🎉✨🔥⭐️💡","😊😋😛😜🤪","👋🙌✌️💪🤝","🐱🐶🐰🐻🐼"]

    static func token(index: Int, mode: Int, dx: Double = 0, dy: Double = 0, radius: Double = 16) -> String {
        if index >= 15 { return modes[index - 15] }
        if index >= 12 { return DuplexKeyEngine.initialToken(forKeyIndex: index) }
        if mode == 2 { return DuplexKeyEngine.flick(rowIndex: index, dx: dx, dy: dy, radius: radius) }
        let values = Array((mode == 1 ? letters : mode == 0 ? digits : faces)[index])
        let dir = hypot(dx, dy) < radius ? 0 : abs(dx) > abs(dy) ? (dx < 0 ? 1 : 3) : (dy < 0 ? 2 : 4)
        return String(values[dir < values.count ? dir : 0])
    }
}

/// Each clause keeps its original kana even when the host displays kanji.
/// A punctuation run stays attached to its clause until explicit confirmation.
struct LiveClause {
    var kana = ""
    var display = ""
    var suffix = ""
    var visible: String { display + suffix }

    static func punctuation(_ token: String) -> Bool {
        token.count == 1 && "、。？！…!?，．「」".contains(token)
    }

    static func exact(_ kana: String, results: [(text: String, ruby: String)]) -> String {
        guard kana.count >= 2 else { return kana }
        let target = kana.applyingTransform(.hiraganaToKatakana, reverse: false) ?? kana
        return results.first { !$0.text.isEmpty && $0.ruby == target }?.text ?? kana
    }

    /// Keep the converted prefix visible during the debounce interval.
    mutating func revise(to value: String) {
        if !kana.isEmpty && value.count > kana.count && value.hasPrefix(kana) {
            display += String(value.dropFirst(kana.count))
        } else {
            display = value
        }
        kana = value
    }

    mutating func deleteLast() {
        if !suffix.isEmpty { suffix.removeLast() }
        else if !kana.isEmpty { kana.removeLast(); display = kana }
    }
}
