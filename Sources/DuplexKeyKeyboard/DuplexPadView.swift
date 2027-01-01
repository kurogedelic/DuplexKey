// SPDX-License-Identifier: GPL-3.0-only
import UIKit

enum SplitKeySpacing {
    static func inset(width: CGFloat, height: CGFloat) -> CGFloat {
        // Two half-gaps form each gutter, including the center seam.
        min(3, max(2, min(width, height) / 20))
    }
}

protocol DuplexPadViewDelegate: AnyObject {
    func padView(_ padView: DuplexPadView, didBegin stroke: DuplexStroke)
    func padView(_ padView: DuplexPadView, didUpdate stroke: DuplexStroke)
    func padView(_ padView: DuplexPadView, didFinish stroke: DuplexStroke, cancel: Bool)
    func padView(_ padView: DuplexPadView, space stroke: DuplexStroke, cursor event: SpaceCursorEvent) -> Bool
}

final class DuplexPadView: UIView {
    private struct ActiveTouch {
        let keyIndex: Int
        let startPoint: CGPoint
        let stroke: DuplexStroke
    }

    weak var delegate: DuplexPadViewDelegate?
    var flickRadius: Double = DuplexKeyEngine.defaultFlickRadius

    var vowelPad = false { didSet { if oldValue != vowelPad { refresh() } } }
    private var guideTasks: [Int: Task<Void, Never>] = [:]
    private var guides: [Int: FlickGuide] = [:]
    var onLayoutRequest: (() -> Void)?
    var kanaOnly = false { didSet { if kanaOnly != oldValue { setNeedsLayout() } } }
    /// Split layouts move ゛, わ and 、。?! to the shared bottom row.
    var hidesBottomRow = false { didSet { if hidesBottomRow != oldValue { setNeedsLayout() } } }
    /// Shows only one kana key, used by the shared bottom row (わ, 、。?!).
    var soloKey: Int? { didSet { if soloKey != oldValue { setNeedsLayout() } } }
    /// The settings button is laid over this key in the single-pad layouts.
    var settingsKeyFrame: CGRect {
        let w = bounds.width / 5, h = bounds.height / 4
        return CGRect(x: 0, y: 3 * h, width: w, height: h)
            .insetBy(dx: w < 52 ? 1.5 : 3, dy: h < 45 ? 2 : 3.5)
    }
    var onSettingsRequest: (() -> Void)?
    private var rows: Int { kanaOnly && hidesBottomRow ? 3 : 4 }
    var mode = 2 { didSet { refresh() } }
    var uppercase = false { didSet { refresh() } }
    var composing = false { didSet { refresh() } }
    private var bubbles: [Int: FlickBubble] = [:]
    private var keyLabels: [UILabel] = []
    private var activeTouches: [ObjectIdentifier: ActiveTouch] = [:]
    private var spaceHold: Task<Void, Never>?
    private var spaceHoldStroke: DuplexStroke?
    private var spaceCursorStroke: DuplexStroke?
    private var spaceLatestX: Double = 0

    private static let keyBackgroundColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 66 / 255.0, alpha: 1) : .white
    }
    private static let actionKeyBackgroundColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 45 / 255.0, alpha: 1)
            : UIColor(red: 0.68, green: 0.71, blue: 0.75, alpha: 1)
    }

    private func token(_ i: Int, dx: Double = 0, dy: Double = 0) -> String {
        if vowelPad && i < 12 { return ThumbInput.rightKeys[i] }
        let value = KanaGrid.token(index: i, mode: mode, dx: dx, dy: dy, radius: flickRadius)
        return uppercase && mode == 1 && i < 12 ? value.uppercased() : value
    }

    private func title(_ i: Int) -> String {
        if vowelPad && i < 12 { return i == 9 ? "小゛゜" : ThumbInput.rightKeys[i] }
        if i == 18 { return "設定" }
        if i >= 15 { return KanaGrid.modes[i - 15] }
        if i == 12 { return "⌫" }
        if i == 13 { return composing ? "変換" : "空白" }
        if i == 14 { return composing ? "確定" : "改行" }
        if mode == 1 { return uppercase ? KanaGrid.letters[i].uppercased() : KanaGrid.letters[i] }
        if mode == 2 && i == 9 { return composing ? "小゛゜" : "^_^" }
        if mode == 2 && i == 10 { return "わ" }
        if mode == 2 && i == 11 { return "、。?!" }
        return token(i)
    }

    private func refresh() {
        for i in keyLabels.indices where !activeTouches.values.contains(where: { $0.keyIndex == i }) {
            restoreKeyAppearance(at: i)
        }
        setNeedsLayout()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        backgroundColor = .clear

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(layoutHold(_:)))
        hold.delaysTouchesEnded = false
        addGestureRecognizer(hold)
        for _ in KanaGrid.slots {
            let label = UILabel()
            label.textAlignment = .center
            label.layer.cornerRadius = 10
            label.layer.cornerCurve = .continuous
            label.clipsToBounds = true
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.55
            label.accessibilityTraits = .keyboardKey
            addSubview(label)
            keyLabels.append(label)
        }
        refresh()
    }

    @objc private func layoutHold(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began { onLayoutRequest?() }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UILongPressGestureRecognizer {
            let key = keyIndex(at: gestureRecognizer.location(in: self))
            return key == 17 || key == 18
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let solo = soloKey {
            for (i, label) in keyLabels.enumerated() { label.isHidden = i != solo }
            let label = keyLabels[solo]
            let inset = SplitKeySpacing.inset(width: bounds.width, height: bounds.height)
            label.frame = bounds.insetBy(dx: inset, dy: inset)
            let size = solo == 11 ? min(15.5, bounds.width * 0.245, bounds.height * 0.34)
                : min(23, bounds.width * 0.5, bounds.height * 0.395)
            label.font = .systemFont(ofSize: max(12, size))
            if let dash = label.viewWithTag(101) {
                dash.frame = CGRect(x: label.bounds.midX + 2.5, y: label.bounds.midY + size * 0.56,
                                    width: size * 0.51, height: 1.2)
            }
            return
        }
        let columns = kanaOnly ? 3 : 5
        let w = bounds.width / CGFloat(columns)
        let h = bounds.height / CGFloat(rows)
        guard w > 0, h > 0 else { return }
        let gap = SplitKeySpacing.inset(width: w, height: h)
        let dx = kanaOnly ? gap : (w < 52 ? 1.5 : 3)
        let dy = kanaOnly ? gap : (h < 45 ? 2 : 3.5)
        for (i, label) in keyLabels.enumerated() {
            label.isHidden = (kanaOnly && i >= 12) || (kanaOnly && hidesBottomRow && (9...11).contains(i))
            if label.isHidden { continue }
            let slot = kanaOnly ? i : KanaGrid.slots[i]
            label.frame = CGRect(x: CGFloat(slot % columns) * w, y: CGFloat(slot / columns) * h,
                                 width: w, height: i == 14 ? 2 * h : h)
                .insetBy(dx: dx, dy: dy)
            let small = i >= 13 || (mode == 2 && (i == 9 || i == 11)) || mode == 1
            let size = small ? min(15.5, w * 0.245, h * 0.34) : min(23, w * 0.5, h * 0.395)
            label.font = .systemFont(ofSize: max(12, size))
            for icon in label.subviews.compactMap({ $0 as? UIImageView }) {
                icon.frame = label.bounds.insetBy(dx: 2, dy: 2)
            }
            if let dash = label.viewWithTag(101) {
                dash.frame = CGRect(x: label.bounds.midX + 2.5, y: label.bounds.midY + size * 0.56,
                                    width: size * 0.51, height: 1.2)
            }
        }
    }

    func cancelAllTouches() {
        let allActive = Array(activeTouches.values)
        activeTouches.removeAll()
        stopSpaceHold()
        for item in allActive {
            restoreKeyAppearance(at: item.keyIndex)
            if spaceCursorStroke === item.stroke {
                spaceCursorStroke = nil
                _ = delegate?.padView(self, space: item.stroke, cursor: .end)
            } else {
                delegate?.padView(self, didFinish: item.stroke, cancel: true)
            }
        }
    }

    func setCursorDimming(_ dimmed: Bool, spaceActive: Bool = false) {
        for (i, label) in keyLabels.enumerated() {
            let isSpace = spaceActive && !kanaOnly && soloKey == nil && i == 13
            label.alpha = dimmed && !isSpace ? 0.45 : 1
            if dimmed && isSpace {
                label.backgroundColor = .systemBlue
            }
        }
    }

    private func stopSpaceHold() {
        spaceHold?.cancel()
        spaceHold = nil
        spaceHoldStroke = nil
    }

    private func startSpaceHold(for active: ActiveTouch, touch: UITouch) {
        stopSpaceHold()
        let stroke = active.stroke
        spaceHoldStroke = stroke
        spaceLatestX = Double(touch.location(in: nil).x)
        spaceHold = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(SpaceCursorTracker.holdDelay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.spaceHoldStroke === stroke,
                  self.activeTouches.values.contains(where: { $0.stroke === stroke }) else { return }
            self.spaceHold = nil
            self.spaceHoldStroke = nil
            if self.delegate?.padView(self, space: stroke, cursor: .begin(self.spaceLatestX)) == true {
                self.spaceCursorStroke = stroke
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            let point = touch.location(in: self)
            guard let keyIndex = keyIndex(at: point) else { continue }
            if activeTouches.values.contains(where: { $0.keyIndex == keyIndex }) {
                continue
            }
            if keyIndex == 18 && !kanaOnly {
                onSettingsRequest?()
                continue
            }
            let token = self.token(keyIndex)
            let stroke = DuplexStroke(token: token)
            let active = ActiveTouch(keyIndex: keyIndex, startPoint: point, stroke: stroke)
            activeTouches[ObjectIdentifier(touch)] = active
            applyActiveAppearance(at: keyIndex, displayText: keyIndex < 12 ? token : title(keyIndex))
            delegate?.padView(self, didBegin: stroke)
            scheduleGuide(for: active, id: ObjectIdentifier(touch))
            if keyIndex == 13 && !kanaOnly && soloKey == nil && spaceCursorStroke == nil {
                startSpaceHold(for: active, touch: touch)
            }
        }
    }

    private func scheduleGuide(for active: ActiveTouch, id: ObjectIdentifier) {
        let i = active.keyIndex
        guard !vowelPad, i < 12 else { return }
        let choices = ThumbInput.choices(index: i, mode: mode, uppercase: uppercase)
        guard Set(choices).count > 1 else { return }
        guideTasks[i] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 270_000_000)
            guard !Task.isCancelled, let self, self.activeTouches[id]?.stroke === active.stroke,
                  let host = self.superview else { return }
            let guide = FlickGuide(frame: .zero)
            self.guides[i] = guide
            host.addSubview(guide)
            let key = self.convert(self.keyLabels[i].frame, to: host)
            guide.show(choices, key: key, area: host.bounds.insetBy(dx: 3, dy: 3))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let active = activeTouches[id] else { continue }
            if spaceCursorStroke === active.stroke {
                _ = delegate?.padView(self, space: active.stroke, cursor: .move(Double(touch.location(in: nil).x)))
                continue
            }
            if spaceHoldStroke === active.stroke {
                let point = touch.location(in: self)
                spaceLatestX = Double(touch.location(in: nil).x)
                if !SpaceCursorTracker.allowsHold(dx: Double(point.x - active.startPoint.x),
                                                  dy: Double(point.y - active.startPoint.y)) {
                    stopSpaceHold()
                }
            }
            updateStroke(for: active, at: touch.location(in: self))
            delegate?.padView(self, didUpdate: active.stroke)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches: touches, cancel: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches: touches, cancel: true)
    }

    private func finish(touches: Set<UITouch>, cancel: Bool) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let active = activeTouches.removeValue(forKey: id) else { continue }
            if spaceHoldStroke === active.stroke { stopSpaceHold() }
            if spaceCursorStroke === active.stroke {
                spaceCursorStroke = nil
                if !cancel {
                    _ = delegate?.padView(self, space: active.stroke, cursor: .move(Double(touch.location(in: nil).x)))
                }
                restoreKeyAppearance(at: active.keyIndex)
                _ = delegate?.padView(self, space: active.stroke, cursor: .end)
                continue
            }
            if !cancel {
                updateStroke(for: active, at: touch.location(in: self))
            }
            restoreKeyAppearance(at: active.keyIndex)
            delegate?.padView(self, didFinish: active.stroke, cancel: cancel)
        }
    }

    private func updateStroke(for active: ActiveTouch, at point: CGPoint) {
        guard active.keyIndex < 12, !vowelPad else { return }
        let delta = CGPoint(x: point.x - active.startPoint.x, y: point.y - active.startPoint.y)
        active.stroke.token = token(active.keyIndex, dx: Double(delta.x), dy: Double(delta.y))
        let i = active.keyIndex
        let outside = hypot(delta.x, delta.y) >= CGFloat(flickRadius)
        if outside { guideTasks.removeValue(forKey: i)?.cancel() }
        if let guide = guides[i] {
            guide.highlight(active.stroke.token)
            return
        }
        if outside && active.stroke.token != token(i) {
            let bubble = bubbles[i] ?? FlickBubble()
            if bubble.superview == nil {
                bubbles[i] = bubble
                addSubview(bubble)
            }
            bubble.present(active.stroke.token, from: keyLabels[i].frame, delta: delta, in: bounds)
        } else {
            bubbles.removeValue(forKey: i)?.removeFromSuperview()
        }
        keyLabels[active.keyIndex].text = active.stroke.token
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        if let solo = soloKey { return solo }
        let columns = kanaOnly ? 3 : 5
        let slot = Int(point.y * CGFloat(rows) / bounds.height) * columns + Int(point.x * CGFloat(columns) / bounds.width)
        guard let key = KanaGrid.key(at: slot, kanaOnly: kanaOnly) else { return nil }
        if kanaOnly && hidesBottomRow && (9...11).contains(key) { return nil }
        return key
    }

    private func applyActiveAppearance(at index: Int, displayText: String) {
        let label = keyLabels[index]
        label.backgroundColor = .systemGray
        label.textColor = .white
        if index >= 12 { return }
        label.subviews.forEach { $0.isHidden = true }
        label.text = displayText
    }

    private func restoreKeyAppearance(at index: Int) {
        guideTasks.removeValue(forKey: index)?.cancel()
        guides.removeValue(forKey: index)?.removeFromSuperview()
        bubbles.removeValue(forKey: index)?.removeFromSuperview()
        let label = keyLabels[index]
        let normal = index != mode + 15
        label.backgroundColor = normal ? Self.keyBackgroundColor : Self.actionKeyBackgroundColor
        label.textColor = .label
        label.subviews.forEach { $0.removeFromSuperview() }
        label.text = title(index)
        label.accessibilityLabel = title(index)
        var symbol: String?
        switch index {
        case 12: symbol = "delete.left"; label.accessibilityLabel = "削除"
        case 14 where !composing: symbol = "return"
        case 18: symbol = "gearshape"; label.accessibilityLabel = "設定"
        case 10 where mode == 2 && !vowelPad:
            let dash = UIView()
            dash.tag = 101
            dash.backgroundColor = .label
            label.addSubview(dash)
        default: break
        }
        if let symbol, let image = UIImage(systemName: symbol) {
            label.text = nil
            let icon = UIImageView(image: image)
            icon.tintColor = .label
            icon.contentMode = .center
            icon.preferredSymbolConfiguration = .init(pointSize: bounds.width < 235 ? 16 : 22, weight: .regular)
            label.addSubview(icon)
        }
        setNeedsLayout()
    }
}

/// One overlay per finger. The point always faces the original key.
private final class FlickBubble: UIView {
    private let text = UILabel()
    private let shape = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(shape)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)
        text.textAlignment = .center
        text.textColor = .label
        addSubview(text)
    }

    required init?(coder: NSCoder) { fatalError() }

    func present(_ value: String, from key: CGRect, delta: CGPoint, in area: CGRect) {
        let horizontal = abs(delta.x) > abs(delta.y)
        let x: CGFloat = horizontal ? (delta.x < 0 ? -1 : 1) : 0
        let y: CGFloat = horizontal ? 0 : (delta.y < 0 ? -1 : 1)
        let size = min(80, max(48, key.width + 6), key.height * 1.7)
        let tip: CGFloat = 12
        let cx = min(area.maxX - size/2, max(size/2, key.midX + x * (key.width + size)/2))
        let cy = min(area.maxY - size/2, max(-36 + size/2, key.midY + y * (key.height + size)/2))
        frame = CGRect(x: cx - size/2, y: cy - size/2, width: size, height: size)
        let path = UIBezierPath(roundedRect: bounds, cornerRadius: 11)
        let base = CGPoint(x: size/2 - x * (size/2 - 1), y: size/2 - y * (size/2 - 1))
        path.move(to: CGPoint(x: base.x + y * tip, y: base.y - x * tip))
        path.addLine(to: CGPoint(x: base.x - x * tip, y: base.y - y * tip))
        path.addLine(to: CGPoint(x: base.x - y * tip, y: base.y + x * tip))
        path.close()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path.cgPath
        shape.fillColor = (traitCollection.userInterfaceStyle == .dark ? UIColor(white: 0.28, alpha: 1) : UIColor.white).cgColor
        layer.shadowPath = path.cgPath
        CATransaction.commit()
        text.frame = bounds
        text.font = .systemFont(ofSize: min(32, size * 0.46))
        text.text = value
    }
}

/// Visual only: the originating touch stays captured by the pad until release.
private final class FlickGuide: UIView {
    private var labels: [UILabel] = []

    func show(_ choices: [String], key: CGRect, area: CGRect) {
        isUserInteractionEnabled = false
        let side = min(49, max(34, key.height), area.width / 3, area.height / 3)
        let length = side * 3
        frame = CGRect(x: min(max(area.minX, key.midX - length / 2), area.maxX - length),
                       y: min(max(area.minY, key.midY - length / 2), area.maxY - length),
                       width: length, height: length)
        let cells = [4, 3, 1, 5, 7]
        for (i, choice) in choices.enumerated() where i == 0 || choice != choices[0] {
            let cell = cells[i]
            let label = UILabel(frame: CGRect(x: CGFloat(cell % 3) * side, y: CGFloat(cell / 3) * side,
                                              width: side, height: side).insetBy(dx: 0.75, dy: 0.75))
            label.layer.cornerRadius = 9
            label.clipsToBounds = true
            label.textAlignment = .center
            label.text = choice
            label.font = .systemFont(ofSize: side * 0.56, weight: .medium)
            labels.append(label)
            addSubview(label)
        }
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 3)
        highlight(choices[0])
    }

    func highlight(_ value: String) {
        for label in labels {
            let selected = label.text == value
            label.backgroundColor = selected ? .systemBlue : .secondarySystemBackground
            label.textColor = selected ? .white : .label
        }
    }
}

/// Shared bottom row of the split layouts: [゛] [わ] [空白/変換 ×2] [わ] [、。?!].
/// The わ keys are single-key pads so they keep the flick, bubble and hold guide of the わ key.
final class DuplexBottomRowView: UIView {
    let leftWa = DuplexPadView()
    let rightWa = DuplexPadView()
    let leftMark = UIButton(type: .system)
    let rightMark = DuplexPadView()
    let space = UIButton(type: .system)

    private static let keyColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 66 / 255.0, alpha: 1) : .white
    }
    private static let actionColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 45 / 255.0, alpha: 1)
            : UIColor(red: 0.68, green: 0.71, blue: 0.75, alpha: 1)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        for pad in [leftWa, rightWa] {
            pad.soloKey = 10
            pad.mode = 2
        }
        rightMark.soloKey = 11
        rightMark.mode = 2
        for (button, title) in [(leftMark, "゛"), (space, "空白")] {
            button.setTitle(title, for: .normal)
            button.setTitleColor(.label, for: .normal)
            button.accessibilityLabel = title
            button.layer.cornerRadius = 10
            button.layer.cornerCurve = .continuous
            button.backgroundColor = button === space ? Self.keyColor : Self.actionColor
            addSubview(button)
        }
        leftMark.backgroundColor = Self.actionColor
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSpaceCursor(_ enabled: Bool) {
        space.backgroundColor = enabled ? .systemBlue : Self.keyColor
        space.setTitleColor(enabled ? .white : .label, for: .normal)
    }

    func setComposing(_ composing: Bool) {
        let title = composing ? "変換" : "空白"
        if space.currentTitle != title {
            space.setTitle(title, for: .normal)
            space.accessibilityLabel = title
        }
    }

    // Only the two buttons belong to this overlay. The other cells are
    // independent flick pads underneath it and must receive their own touches.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        [leftMark, space].contains { !$0.isHidden && $0.frame.contains(point) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let unit = bounds.width / 6
        let h = bounds.height
        guard unit > 0, h > 0 else { return }
        let dx = SplitKeySpacing.inset(width: unit, height: h)
        let dy = dx
        leftMark.frame = CGRect(x: 0, y: 0, width: unit, height: h).insetBy(dx: dx, dy: dy)
        space.frame = CGRect(x: 2 * unit, y: 0, width: 2 * unit, height: h).insetBy(dx: dx, dy: dy)
        let small = min(15.5, unit * 0.245, h * 0.34)
        leftMark.titleLabel?.font = .systemFont(ofSize: max(16, small + 4))
        space.titleLabel?.font = .systemFont(ofSize: min(18, max(14, h * 0.30)))
    }
}
