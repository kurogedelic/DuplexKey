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

    /// Drops a pending stroke that turned into a cursor gesture.
    @discardableResult
    public func discard(_ stroke: DuplexStroke) -> [String] {
        guard let index = pending.firstIndex(where: { $0 === stroke }) else { return [] }
        pending.remove(at: index)
        stroke.isDone = true
        stroke.token = ""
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
    static func key(at slot: Int, kanaOnly: Bool) -> Int? {
        if kanaOnly { return (0..<12).contains(slot) ? slot : nil }
        return slot == 19 ? 14 : slots.firstIndex(of: slot)
    }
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

/// Deterministic local conversions. Keep ambiguous matches in the strip only.
enum ReadingHints {
    static func normalize(_ input: String) -> String {
        let kana = input.precomposedStringWithCompatibilityMapping
        // Translate only kana letters. ICU can expand ー to a vowel.
        var result = ""
        for scalar in kana.unicodeScalars {
            if (0x30A1...0x30F6).contains(scalar.value), let hira = Unicode.Scalar(scalar.value - 0x60) {
                result.unicodeScalars.append(hira)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static let words = [
        "あるでゅいーの": "Arduino", "あるでゅいの": "Arduino",
        "あるでぃーの": "Arduino", "あるどぅいーの": "Arduino",
        "あるでゆいーの": "Arduino", "あるでゅーいの": "Arduino",
        "りょうて": "両手", "りょうての": "両手の", "りょうてのとき": "両手の時"
    ]

    static func preferred(_ key: String) -> String? {
        if let word = words[key] { return word }
        guard let n = number(key), n >= 10 else { return nil }
        return String(n)
    }

    static func suggestions(_ key: String) -> [String] {
        if let word = words[key] { return [word] }
        if let n = number(key) { return [String(n)] }
        if key.hasPrefix("あるで") && words.keys.contains(where: { $0.hasPrefix(key) }) {
            return ["Arduino"]
        }
        return []
    }

    // Parse descending units, including sound changes like さんびゃく and はっせん.
    private static let groups: [[(String, Int)]] = [
        [("きゅうせん",9000),("はっせん",8000),("ななせん",7000),("ろくせん",6000),
         ("ごせん",5000),("よんせん",4000),("さんぜん",3000),("にせん",2000),
         ("いっせん",1000),("せん",1000)],
        [("きゅうひゃく",900),("はっぴゃく",800),("ななひゃく",700),("ろっぴゃく",600),
         ("ごひゃく",500),("よんひゃく",400),("さんびゃく",300),("にひゃく",200),("ひゃく",100)],
        [("きゅうじゅう",90),("はちじゅう",80),("ななじゅう",70),("しちじゅう",70),
         ("ろくじゅう",60),("ごじゅう",50),("よんじゅう",40),("さんじゅう",30),
         ("にじゅう",20),("じゅう",10)],
        [("きゅう",9),("く",9),("はち",8),("なな",7),("しち",7),("ろく",6),
         ("ご",5),("よん",4),("し",4),("さん",3),("に",2),("いち",1)]
    ]

    static func number(_ key: String) -> Int? {
        if key == "ぜろ" || key == "れい" { return 0 }
        var rest = key.replacingOccurrences(of: "じゅー", with: "じゅう")
            .replacingOccurrences(of: "きゅー", with: "きゅう")[...]
        var total = 0
        for group in groups {
            if let (sound, value) = group.first(where: { rest.hasPrefix($0.0) }) {
                total += value
                rest = rest.dropFirst(sound.count)
            }
        }
        return rest.isEmpty && total > 0 ? total : nil
    }
}

/// Bounded, in-memory ranking of explicit choices. Never auto-insert a completion.
struct RecentChoices {
    private var list: [(key: String, text: String)] = []

    mutating func remember(_ key: String, _ text: String) {
        guard (2...24).contains(key.count), !text.isEmpty, text.count <= 32 else { return }
        list.removeAll { $0.key == key && $0.text == text }
        list.insert((key, text), at: 0)
        if list.count > 64 { list.removeLast() }
    }

    func ranked(_ key: String) -> [String] {
        guard key.count >= 2 else { return [] }
        let exact = list.filter { $0.key == key }.prefix(3)
        let completions = list.filter { $0.key != key && $0.key.hasPrefix(key) }.prefix(2)
        return exact.map { $0.text } + completions.map { $0.text }
    }
}

/// Indices in the guide are center, left, up, right, down, just like a flick.
enum ThumbInput {
    static let rightKeys = ["あ", "い", "う", "え", "お", "ー", "ゃ", "ゅ", "ょ", "゛", "ん", "、"]

    static func choices(index: Int, mode: Int, uppercase: Bool) -> [String] {
        let vectors = [(0,0), (-1,0), (0,-1), (1,0), (0,1)]
        return vectors.map { x, y in
            let value = KanaGrid.token(index: index, mode: mode, dx: Double(x), dy: Double(y), radius: 0.5)
            return uppercase && mode == 1 ? value.uppercased() : value
        }
    }

    static func combine(row: Int, vowel: Int) -> String? {
        guard (0...4).contains(vowel), [0,1,2,3,4,5,6,7,8,10].contains(row) else { return nil }
        if row == 7 && (vowel == 1 || vowel == 3) { return nil }
        if row == 10 && vowel != 0 && vowel != 4 { return nil }
        if row == 10 && vowel == 4 { return "を" }
        return choices(index: row, mode: 2, uppercase: false)[vowel]
    }
}

/// Keep a pair pending until both fingers lift. Cancellation discards both halves.
final class ThumbChord {
    let first: DuplexStroke
    let second: DuplexStroke
    let output: String
    private var lifted = Set<ObjectIdentifier>()
    private var cancelled = false

    init?(first: DuplexStroke, second: DuplexStroke, left: String, right: String) {
        guard let row = DuplexKeyEngine.rows.firstIndex(where: { String($0.prefix(1)) == left }),
              let vowel = ThumbInput.rightKeys.firstIndex(of: right),
              let text = ThumbInput.combine(row: row, vowel: vowel) else { return nil }
        self.first = first
        self.second = second
        output = text
    }

    func finish(_ stroke: DuplexStroke, cancel: Bool) -> Bool {
        cancelled = cancelled || cancel
        lifted.insert(ObjectIdentifier(stroke))
        guard lifted.count == 2 else { return false }
        first.token = cancelled ? "" : output
        second.token = ""
        return true
    }
}

/// Pure editing decisions shared by the keyboard and the unit tests.
enum KeyboardEditing {
    /// Cursor-right at the end of the text inserts a space instead of moving,
    /// but only while nothing is being composed.
    static func cursorRightInsertsSpace(composing: Bool, contextAfterInput: String?) -> Bool {
        !composing && (contextAfterInput ?? "").isEmpty
    }

    static let pairedBrackets: Set<String> = ["（）", "「」", "『』", "()", "[]", "【】"]

    /// Characters to move the cursor back after a conversion inserts text,
    /// so the cursor lands between a bracket pair.
    static func cursorOffsetAfterConversion(_ text: String) -> Int {
        pairedBrackets.contains(text) ? -1 : 0
    }
}

enum SpaceCursorEvent {
    case begin(Double)
    case move(Double)
    case end
}

/// Converts horizontal dragging on a held space key into cursor steps.
struct SpaceCursorTracker {
    static let holdDelay: Double = 0.4
    static let pointsPerCharacter: Double = 10
    static let movementTolerance: Double = 10

    private var anchorX: Double

    init(startX: Double) {
        anchorX = startX
    }

    static func allowsHold(dx: Double, dy: Double) -> Bool {
        let distance = hypot(dx, dy)
        return distance.isFinite && distance < movementTolerance
    }

    /// Returns the signed number of characters to move. Only horizontal
    /// movement counts; the remainder of a partial step carries over.
    mutating func move(toX x: Double) -> Int {
        guard x.isFinite, anchorX.isFinite else { return 0 }
        let distance = x - anchorX
        guard distance.isFinite else { return 0 }
        let raw = (distance / Self.pointsPerCharacter).rounded(.towardZero)
        let steps = Int(max(-10_000, min(10_000, raw)))
        if steps != 0 {
            anchorX += Double(steps) * Self.pointsPerCharacter
        }
        return steps
    }
}
