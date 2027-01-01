// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import UIKit

final class DuplexKeyEngineTests: XCTestCase {
    func testFlickDirectionsForKaRow() {
        let points: [(Double, Double)] = [
            (1, 1),
            (-16, 0),
            (0, -20),
            (25, 0),
            (0, 30)
        ]
        let result = points.map { DuplexKeyEngine.flick(rowIndex: 1, dx: $0.0, dy: $0.1, radius: 16) }.joined()
        XCTAssertEqual(result, "かきくけこ")
    }

    func testFlickWaRowAndModifierRow() {
        XCTAssertEqual(DuplexKeyEngine.flick(rowIndex: 10, dx: 0, dy: 0, radius: 16), "わ")
        XCTAssertEqual(DuplexKeyEngine.flick(rowIndex: 10, dx: -20, dy: 0, radius: 16), "を")
        XCTAssertEqual(DuplexKeyEngine.flick(rowIndex: 10, dx: 0, dy: -20, radius: 16), "ん")
        XCTAssertEqual(DuplexKeyEngine.flick(rowIndex: 10, dx: 20, dy: 0, radius: 16), "ー")
        XCTAssertEqual(DuplexKeyEngine.flick(rowIndex: 10, dx: 0, dy: 20, radius: 16), "〜")

        // Single-character modifier row always returns "゛" regardless of flick direction
        XCTAssertEqual(DuplexKeyEngine.flick(rowIndex: 9, dx: -30, dy: 0, radius: 16), "゛")
        XCTAssertEqual(DuplexKeyEngine.flick(rowIndex: 9, dx: 0, dy: 30, radius: 16), "゛")
    }

    func testApplyModifierAndDelete() {
        XCTAssertEqual(DuplexKeyEngine.apply("き", token: "゛"), "ぎ")
        XCTAssertEqual(DuplexKeyEngine.apply("ば", token: "゛"), "ぱ")
        XCTAssertEqual(DuplexKeyEngine.apply("ぱ", token: "゛"), "は")
        XCTAssertEqual(DuplexKeyEngine.apply("きよ", token: "゛"), "きょ")
        XCTAssertEqual(DuplexKeyEngine.apply("つ", token: "゛"), "っ")
        XCTAssertEqual(DuplexKeyEngine.apply("っ", token: "゛"), "づ")
        XCTAssertEqual(DuplexKeyEngine.apply("づ", token: "゛"), "つ")
        XCTAssertEqual(DuplexKeyEngine.apply("う", token: "゛"), "ぅ")
        XCTAssertEqual(DuplexKeyEngine.apply("ぅ", token: "゛"), "ゔ")
        XCTAssertEqual(DuplexKeyEngine.apply("ゔ", token: "゛"), "う")
        XCTAssertEqual(DuplexKeyEngine.apply("な", token: "゛"), "な")
        XCTAssertEqual(DuplexKeyEngine.apply("", token: "゛"), "")
        XCTAssertEqual(DuplexKeyEngine.apply("", token: "⌫"), "")
        XCTAssertEqual(DuplexKeyEngine.apply("あいう", token: "⌫"), "あい")
    }

    func testAll24ReleaseAndCancelPermutations() {
        let orders = ["012", "021", "102", "120", "201", "210"]
        let expected = ["がく", "く", "かく", "が"]

        for order in orders {
            for cancel in -1..<3 {
                let stream = DuplexStream()
                let strokes = ["か", "゛", "く"].map { DuplexStroke(token: $0) }
                strokes.forEach { stream.begin($0) }
                XCTAssertEqual(stream.preview(), "がく")

                for ch in order {
                    let index = Int(String(ch))!
                    stream.finish(strokes[index], cancel: index == cancel)
                }

                XCTAssertEqual(stream.value, expected[cancel + 1], "order=\(order) cancel=\(cancel)")
                XCTAssertTrue(stream.pending.isEmpty)
            }
        }
    }

    func testOverlappingTwoThumbSequenceAndCancellation() {
        // Mirrors the pointer replay scenario in test.cjs:
        // Left touches "か", slides left to "き", right taps "゛", left releases -> "ぎ".
        let stream = DuplexStream()

        let left1 = DuplexStroke(token: "か")
        stream.begin(left1)
        left1.token = DuplexKeyEngine.flick(rowIndex: 1, dx: -30, dy: 0, radius: 16)
        XCTAssertEqual(left1.token, "き")

        let right1 = DuplexStroke(token: "゛")
        stream.begin(right1)
        let earlyCommit = stream.finish(right1, cancel: false)
        XCTAssertTrue(earlyCommit.isEmpty)
        XCTAssertEqual(stream.preview(), "ぎ")
        XCTAssertEqual(stream.pendingPreview(contextBeforeInput: ""), "ぎ")

        let finalCommit = stream.finish(left1, cancel: false)
        XCTAssertEqual(finalCommit, ["き", "゛"])
        XCTAssertEqual(stream.value, "ぎ")

        // Second sequence: left cancels after right tapped "゛" -> "ぎ" cycles back to "き"
        let left2 = DuplexStroke(token: "き")
        stream.begin(left2)
        let right2 = DuplexStroke(token: "゛")
        stream.begin(right2)
        stream.finish(right2, cancel: false)
        let secondCommit = stream.finish(left2, cancel: true)
        XCTAssertEqual(secondCommit, ["゛"])
        XCTAssertEqual(stream.value, "き")
    }

    func testComputeEditForTextDocumentProxy() {
        // Batch of overlapping strokes committing together
        XCTAssertEqual(
            DuplexKeyEngine.computeEdit(contextBeforeInput: "", tokens: ["き", "゛"]),
            DuplexTextEdit(deleteBackwardCount: 0, insertText: "ぎ")
        )
        // Modifier on already-committed character in host text field
        XCTAssertEqual(
            DuplexKeyEngine.computeEdit(contextBeforeInput: "あき", tokens: ["゛"]),
            DuplexTextEdit(deleteBackwardCount: 1, insertText: "ぎ")
        )
        // Delete when host context is empty (e.g., start of line after newline)
        XCTAssertEqual(
            DuplexKeyEngine.computeEdit(contextBeforeInput: "", tokens: ["⌫"]),
            DuplexTextEdit(deleteBackwardCount: 1, insertText: "")
        )
        // Delete past known context and then insert
        XCTAssertEqual(
            DuplexKeyEngine.computeEdit(contextBeforeInput: "か", tokens: ["⌫", "⌫", "か"]),
            DuplexTextEdit(deleteBackwardCount: 2, insertText: "か")
        )
        // Insert then immediately delete within same batch -> net no-op
        XCTAssertEqual(
            DuplexKeyEngine.computeEdit(contextBeforeInput: "あ", tokens: ["い", "⌫"]),
            DuplexTextEdit(deleteBackwardCount: 0, insertText: "")
        )
    }

    func testKanaGrid() {
        XCTAssertEqual(KanaGrid.slots + [19], [1,2,3,6,7,8,11,12,13,16,17,18,4,9,14,0,5,10,15,19])
        XCTAssertEqual(Set(KanaGrid.slots).count, 19)
        XCTAssertEqual(KanaGrid.token(index: 1, mode: 2, dx: -24), "き")
        XCTAssertEqual(KanaGrid.token(index: 7, mode: 2, dy: 24), "よ")
        XCTAssertEqual(KanaGrid.token(index: 9, mode: 2), "゛")
        XCTAssertEqual(KanaGrid.token(index: 12, mode: 1), "⌫")
        XCTAssertEqual(KanaGrid.token(index: 14, mode: 2), "\n")
        XCTAssertEqual(KanaGrid.token(index: 1, mode: 1, dy: -24), "c")
        XCTAssertEqual(KanaGrid.token(index: 10, mode: 0), "0")
    }

    func testPunctuationStaysWithLiveConversion() {
        var part = LiveClause(kana: "きょう", display: "今日")
        for token in ["？", "？", "、", "！", "。"] {
            XCTAssertTrue(LiveClause.punctuation(token))
            part.suffix += token
        }
        XCTAssertEqual(part.visible, "今日？？、！。")
        part.deleteLast()
        part.display = "きょう"
        XCTAssertEqual(part.visible, "きょう？？、！")
        XCTAssertEqual(part.kana, "きょう")
        XCTAssertFalse(LiveClause.punctuation("き"))
    }

    func testLiveConversionRejectsLongerPredictions() {
        let choices = [(text: "今日は", ruby: "キョウハ"), (text: "今日", ruby: "キョウ")]
        XCTAssertEqual(LiveClause.exact("きょう", results: choices), "今日")
        XCTAssertEqual(LiveClause.exact("きょ", results: choices), "きょ")
        XCTAssertEqual(LiveClause.exact("こ", results: [("子", "コ")]), "こ")
    }

    func testConvertedPrefixDoesNotFlashBackWhileTyping() {
        var part = LiveClause(kana: "きょう", display: "今日")
        part.revise(to: "きょうは")
        XCTAssertEqual(part.visible, "今日は")
        part.revise(to: "きょう")
        XCTAssertEqual(part.visible, "きょう")
    }

    func testLocalReadingHints() {
        for input in ["よんじゅうご", "よんじゅーご", "ヨンジューゴ", "ﾖﾝｼﾞｭｰｺﾞ"] {
            XCTAssertEqual(ReadingHints.preferred(ReadingHints.normalize(input)), "45")
        }
        XCTAssertEqual(ReadingHints.number("にせんろっぴゃくきゅうじゅうに"), 2692)
        XCTAssertNil(ReadingHints.number("よんじゅうごにん"))
        XCTAssertNil(ReadingHints.number("じゅうじゅう"))
        XCTAssertNil(ReadingHints.preferred("に"))
        XCTAssertEqual(ReadingHints.suggestions("に"), ["2"])
        XCTAssertEqual(ReadingHints.preferred("りょうて"), "両手")
        for input in ["あるデュいーの", "アルデュイーノ", "あるでゅいの"] {
            XCTAssertEqual(ReadingHints.preferred(ReadingHints.normalize(input)), "Arduino")
        }
        XCTAssertNil(ReadingHints.preferred("あるでゅ"))
        XCTAssertEqual(ReadingHints.suggestions("あるでゅ"), ["Arduino"])
    }

    func testDualPadsHaveOnlyTwelveKanaSlots() {
        for i in 0..<12 { XCTAssertEqual(KanaGrid.key(at: i, kanaOnly: true), i) }
        XCTAssertNil(KanaGrid.key(at: 12, kanaOnly: true))
        XCTAssertEqual(KanaGrid.key(at: 19, kanaOnly: false), 14)
    }

    func testRecentChoicesRankExactBeforePrefix() {
        var memory = RecentChoices()
        memory.remember("きょう", "京")
        memory.remember("きょう", "今日")
        memory.remember("きょうと", "京都")
        XCTAssertEqual(memory.ranked("きょう"), ["今日", "京", "京都"])
        XCTAssertTrue(memory.ranked("き").isEmpty)
    }

    func testLongVowelsAreNotExpanded() {
        XCTAssertEqual(ReadingHints.normalize("あるデュいーの"), "あるでゅいーの")
        XCTAssertEqual(ReadingHints.normalize("アルデュイーノ"), "あるでゅいーの")
    }

    func testGuideAgreesWithFlick() {
        XCTAssertEqual(ThumbInput.choices(index: 1, mode: 2, uppercase: false), ["か","き","く","け","こ"])
        XCTAssertEqual(ThumbInput.choices(index: 10, mode: 2, uppercase: false), ["わ","を","ん","ー","〜"])
        XCTAssertNil(ThumbInput.combine(row: 7, vowel: 1))
        XCTAssertEqual(ThumbInput.combine(row: 10, vowel: 4), "を")
    }

    func testChordEitherHandAndCancellation() throws {
        for firstIsLeft in [true, false] {
            for cancel in [true, false] {
                let first = DuplexStroke(token: firstIsLeft ? "か" : "い")
                let second = DuplexStroke(token: firstIsLeft ? "い" : "か")
                let pair = try XCTUnwrap(ThumbChord(first: first, second: second, left: "か", right: "い"))
                XCTAssertFalse(pair.finish(second, cancel: cancel))
                XCTAssertTrue(pair.finish(first, cancel: false))
                XCTAssertEqual(first.token, cancel ? "" : "き")
                XCTAssertEqual(second.token, "")
            }
        }
    }

    func testControlsRespectPendingFlick() {
        let stream = DuplexStream()
        let kana = DuplexStroke(token: "き")
        let delete = DuplexStroke(token: "⌫")
        stream.begin(kana)
        stream.begin(delete)
        XCTAssertTrue(stream.finish(delete).isEmpty)
        XCTAssertEqual(stream.finish(kana), ["き", "⌫"])
        XCTAssertEqual(stream.value, "")
    }

    func testCursorRightAtEndInsertsSpaceOnlyWhenNotComposing() {
        XCTAssertTrue(KeyboardEditing.cursorRightInsertsSpace(composing: false, contextAfterInput: nil))
        XCTAssertTrue(KeyboardEditing.cursorRightInsertsSpace(composing: false, contextAfterInput: ""))
        XCTAssertFalse(KeyboardEditing.cursorRightInsertsSpace(composing: false, contextAfterInput: "あ"))
        XCTAssertFalse(KeyboardEditing.cursorRightInsertsSpace(composing: false, contextAfterInput: "\n"))
        XCTAssertFalse(KeyboardEditing.cursorRightInsertsSpace(composing: true, contextAfterInput: nil))
        XCTAssertFalse(KeyboardEditing.cursorRightInsertsSpace(composing: true, contextAfterInput: ""))
    }

    func testSpaceCursorMovesHorizontallyInSteps() {
        var tracker = SpaceCursorTracker(startX: 100)
        XCTAssertEqual(tracker.move(toX: 100), 0)
        XCTAssertEqual(tracker.move(toX: 109), 0)
        XCTAssertEqual(tracker.move(toX: 110), 1)
        XCTAssertEqual(tracker.move(toX: 135), 2)
        // The remaining 5 pt carries over to the next movement.
        XCTAssertEqual(tracker.move(toX: 140), 1)
        XCTAssertEqual(tracker.move(toX: 131), 0)
        XCTAssertEqual(tracker.move(toX: 130), -1)
        XCTAssertEqual(tracker.move(toX: 100), -3)
        XCTAssertEqual(tracker.move(toX: .nan), 0)
        XCTAssertEqual(tracker.move(toX: .infinity), 0)
        XCTAssertEqual(tracker.move(toX: 100), 0)
    }

    func testSpaceCursorHoldRequiresLittleInitialMovement() {
        XCTAssertTrue(SpaceCursorTracker.allowsHold(dx: 0, dy: 0))
        XCTAssertTrue(SpaceCursorTracker.allowsHold(dx: 3, dy: -4))
        XCTAssertFalse(SpaceCursorTracker.allowsHold(dx: 10, dy: 0))
        XCTAssertFalse(SpaceCursorTracker.allowsHold(dx: 0, dy: -12))
        XCTAssertFalse(SpaceCursorTracker.allowsHold(dx: .nan, dy: 0))
    }

    func testDiscardingSpaceKeepsOtherStrokesInOrder() {
        let stream = DuplexStream()
        let first = DuplexStroke(token: "か")
        let space = DuplexStroke(token: " ")
        let later = DuplexStroke(token: "さ")
        stream.begin(space)
        stream.begin(later)
        XCTAssertEqual(stream.finish(later), [])
        XCTAssertEqual(stream.discard(space), ["さ"])
        XCTAssertEqual(stream.value, "さ")
        XCTAssertTrue(stream.pending.isEmpty)

        let secondSpace = DuplexStroke(token: " ")
        stream.begin(first)
        stream.begin(secondSpace)
        XCTAssertEqual(stream.discard(secondSpace), [])
        XCTAssertEqual(stream.pending.count, 1)
        XCTAssertEqual(stream.discard(secondSpace), [])
        XCTAssertEqual(stream.finish(first), ["か"])
        XCTAssertEqual(stream.value, "さか")
    }

    func testPairedBracketConversionMovesCursorInside() {
        for pair in ["（）", "「」", "『』", "()", "[]", "【】"] {
            XCTAssertEqual(KeyboardEditing.cursorOffsetAfterConversion(pair), -1, pair)
        }
        for other in ["（", "）", "かっこ", "（注）", "「はい」", "", "【]", "<>"] {
            XCTAssertEqual(KeyboardEditing.cursorOffsetAfterConversion(other), 0, other)
        }
    }
}

final class KeyboardStartupTests: XCTestCase {
    @MainActor
    func testKeyboardLoadsAndReceivesTouchesAcrossLayouts() async throws {
        let saved = UserDefaults.standard.object(forKey: "layout")
        defer { UserDefaults.standard.set(saved, forKey: "layout") }
        let controller = KeyboardViewController()
        controller.loadViewIfNeeded()
        let root = try XCTUnwrap(controller.view)
        for width: CGFloat in [402, 320, 768, 1194] {
            root.frame = CGRect(x: 0, y: 0, width: width, height: 278)
            for mode in [1, 0, 3, 2, 4, 1] {
                controller.selectLayout(mode)
                controller.viewDidLayoutSubviews()
                root.layoutIfNeeded()
                let pads = root.subviews.compactMap { $0 as? DuplexPadView }.filter { !$0.isHidden }
                let split = mode == 1 || mode == 4
                XCTAssertEqual(pads.count, split ? 5 : 1)
                for pad in pads {
                    pad.layoutIfNeeded()
                    XCTAssertGreaterThan(pad.bounds.width, 0)
                    let middle = CGPoint(x: pad.frame.midX, y: pad.frame.midY)
                    XCTAssertTrue(root.hitTest(middle, with: nil) === pad, "blocked pad in mode \(mode)")
                }
                let gear = try XCTUnwrap(root.subviews.first { $0.accessibilityLabel == "設定" })
                let point = CGPoint(x: gear.frame.midX, y: gear.frame.midY)
                XCTAssertTrue(root.hitTest(point, with: nil) === gear)
                let bar = try XCTUnwrap(root.subviews.first { $0 is UIScrollView })
                XCTAssertFalse(bar.frame.intersects(gear.frame))
                if split {
                    let row = try XCTUnwrap(root.subviews.compactMap { $0 as? DuplexBottomRowView }.first)
                    row.layoutIfNeeded()
                    let mainPads = pads.filter { $0.soloKey == nil }.sorted { $0.frame.minX < $1.frame.minX }
                    XCTAssertEqual(mainPads.count, 2)
                    guard mainPads.count == 2 else { continue }
                    let labels = mainPads.flatMap { pad in
                        pad.subviews.compactMap { $0 as? UILabel }.filter { !$0.isHidden }
                            .map { $0.convert($0.bounds, to: root) }.sorted { $0.minY < $1.minY }.prefix(3)
                    }.sorted { $0.minX < $1.minX }
                    XCTAssertEqual(labels.count, 6)
                    guard labels.count == 6 else { continue }
                    let space = row.space.convert(row.space.bounds, to: root)
                    let gap = labels[1].minX - labels[0].maxX
                    for i in 1..<6 {
                        XCTAssertEqual(labels[i].minX - labels[i - 1].maxX, gap, accuracy: 0.6)
                    }
                    XCTAssertEqual(gear.frame.maxX + gap, labels[0].minX, accuracy: 0.6)
                    XCTAssertEqual(gear.frame.minY, space.minY, accuracy: 0.6)
                    XCTAssertEqual(gear.frame.maxY, space.maxY, accuracy: 0.6)
                    XCTAssertEqual(space.minX, labels[2].minX, accuracy: 0.6)
                    XCTAssertEqual(space.maxX, labels[3].maxX, accuracy: 0.6)
                    XCTAssertEqual(row.leftWa.frame.midX, labels[1].midX, accuracy: 0.6)
                    XCTAssertEqual(row.rightWa.frame.midX, labels[4].midX, accuracy: 0.6)
                    XCTAssertTrue(root.hitTest(CGPoint(x: space.midX, y: space.midY), with: nil) === row.space)
                }
                let frames = root.subviews.map { $0.frame }
                controller.viewDidLayoutSubviews()
                XCTAssertEqual(root.subviews.map { $0.frame }, frames)
            }
        }
    }
}
