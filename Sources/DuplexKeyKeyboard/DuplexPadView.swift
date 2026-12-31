// SPDX-License-Identifier: GPL-3.0-only
import UIKit

protocol DuplexPadViewDelegate: AnyObject {
    func padView(_ padView: DuplexPadView, didBegin stroke: DuplexStroke)
    func padView(_ padView: DuplexPadView, didUpdate stroke: DuplexStroke)
    func padView(_ padView: DuplexPadView, didFinish stroke: DuplexStroke, cancel: Bool)
}

final class DuplexPadView: UIView {
    private struct ActiveTouch {
        let keyIndex: Int
        let startPoint: CGPoint
        let stroke: DuplexStroke
    }

    weak var delegate: DuplexPadViewDelegate?
    var flickRadius: Double = DuplexKeyEngine.defaultFlickRadius

    var mode = 2 { didSet { refresh() } }
    var uppercase = false { didSet { refresh() } }
    var composing = false { didSet { refresh() } }
    private var keyLabels: [UILabel] = []
    private var activeTouches: [ObjectIdentifier: ActiveTouch] = [:]

    private static let keyBackgroundColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.36, alpha: 1) : .white
    }
    private static let actionKeyBackgroundColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.22, alpha: 1)
            : UIColor(red: 0.68, green: 0.71, blue: 0.75, alpha: 1)
    }

    private func token(_ i: Int, dx: Double = 0, dy: Double = 0) -> String {
        let value = KanaGrid.token(index: i, mode: mode, dx: dx, dy: dy, radius: flickRadius)
        return uppercase && mode == 1 && i < 12 ? value.uppercased() : value
    }

    private func title(_ i: Int) -> String {
        if i >= 15 { return KanaGrid.modes[i - 15] }
        if i == 12 { return "⌫" }
        if i == 13 { return composing ? "変換" : "空白" }
        if i == 14 { return composing ? "確定" : "改行" }
        if mode == 1 { return uppercase ? KanaGrid.letters[i].uppercased() : KanaGrid.letters[i] }
        if mode == 2 && i == 9 { return "小゛゜" }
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

        for _ in KanaGrid.slots {
            let label = UILabel()
            label.textAlignment = .center
            label.layer.cornerRadius = 9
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

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width / 5
        let h = bounds.height / 4
        guard w > 0, h > 0 else { return }
        for (i, label) in keyLabels.enumerated() {
            let slot = KanaGrid.slots[i]
            label.frame = CGRect(x: CGFloat(slot % 5) * w, y: CGFloat(slot / 5) * h,
                                 width: w, height: i == 14 ? 2 * h : h)
                .insetBy(dx: w < 52 ? 1.5 : 3, dy: h < 45 ? 2 : 3.5)
            let small = i >= 13 || (mode == 2 && (i == 9 || i == 11)) || mode == 1
            let size = small ? min(18, w * 0.29, h * 0.39) : min(27, w * 0.5, h * 0.52)
            label.font = .systemFont(ofSize: max(12, size))
        }
    }

    func cancelAllTouches() {
        let allActive = Array(activeTouches.values)
        activeTouches.removeAll()
        for item in allActive {
            restoreKeyAppearance(at: item.keyIndex)
            delegate?.padView(self, didFinish: item.stroke, cancel: true)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            let point = touch.location(in: self)
            guard let keyIndex = keyIndex(at: point) else { continue }
            if activeTouches.values.contains(where: { $0.keyIndex == keyIndex }) {
                continue
            }
            let token = self.token(keyIndex)
            let stroke = DuplexStroke(token: token)
            let active = ActiveTouch(keyIndex: keyIndex, startPoint: point, stroke: stroke)
            activeTouches[ObjectIdentifier(touch)] = active
            applyActiveAppearance(at: keyIndex, displayText: keyIndex < 12 ? token : title(keyIndex))
            delegate?.padView(self, didBegin: stroke)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let active = activeTouches[id] else { continue }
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
            if !cancel {
                updateStroke(for: active, at: touch.location(in: self))
            }
            restoreKeyAppearance(at: active.keyIndex)
            delegate?.padView(self, didFinish: active.stroke, cancel: cancel)
        }
    }

    private func updateStroke(for active: ActiveTouch, at point: CGPoint) {
        guard active.keyIndex < 12 else { return }
        active.stroke.token = token(active.keyIndex, dx: Double(point.x - active.startPoint.x),
                                    dy: Double(point.y - active.startPoint.y))
        keyLabels[active.keyIndex].text = active.stroke.token
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        let slot = Int(point.y * 4 / bounds.height) * 5 + Int(point.x * 5 / bounds.width)
        return slot == 19 ? 14 : KanaGrid.slots.firstIndex(of: slot)
    }

    private func applyActiveAppearance(at index: Int, displayText: String) {
        let label = keyLabels[index]
        label.backgroundColor = .systemGray
        label.textColor = .white
        label.text = displayText
    }

    private func restoreKeyAppearance(at index: Int) {
        let label = keyLabels[index]
        let normal = index < 12 || index == mode + 15
        label.backgroundColor = normal ? Self.keyBackgroundColor : Self.actionKeyBackgroundColor
        label.textColor = .label
        label.text = title(index)
    }
}
