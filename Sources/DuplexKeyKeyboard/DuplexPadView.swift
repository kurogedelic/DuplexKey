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

    private let columns = 3
    private let rowCount = 5
    private let keySpacing: CGFloat = 5
    private var keyLabels: [UILabel] = []
    private var activeTouches: [ObjectIdentifier: ActiveTouch] = [:]

    private static let activeKeyColor = UIColor(red: 0x11 / 255.0, green: 0x4c / 255.0, blue: 0xa1 / 255.0, alpha: 1.0)
    private static let lightKeyColor = UIColor.white
    private static let lightActionKeyColor = UIColor(red: 0xcf / 255.0, green: 0xda / 255.0, blue: 0xdf / 255.0, alpha: 1.0)
    private static let lightKeyTextColor = UIColor(red: 0x14 / 255.0, green: 0x2d / 255.0, blue: 0x44 / 255.0, alpha: 1.0)

    private static let keyBackgroundColor = UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor.secondarySystemBackground : lightKeyColor
    }

    private static let actionKeyBackgroundColor = UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor.tertiarySystemBackground : lightActionKeyColor
    }

    private static let keyTextColor = UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor.label : lightKeyTextColor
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

        for (index, title) in DuplexKeyEngine.keyLabels.enumerated() {
            let label = UILabel()
            label.text = title
            label.textAlignment = .center
            label.textColor = Self.keyTextColor
            label.backgroundColor = index >= 12 ? Self.actionKeyBackgroundColor : Self.keyBackgroundColor
            label.layer.cornerRadius = 8
            label.layer.masksToBounds = false
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = 0.16
            label.layer.shadowRadius = 0.5
            label.layer.shadowOffset = CGSize(width: 0, height: 1.5)
            label.isUserInteractionEnabled = false
            label.accessibilityTraits = .keyboardKey
            addSubview(label)
            keyLabels.append(label)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        let totalHSpacing = keySpacing * CGFloat(columns - 1)
        let totalVSpacing = keySpacing * CGFloat(rowCount - 1)
        let keyWidth = floor((bounds.width - totalHSpacing) / CGFloat(columns))
        let keyHeight = floor((bounds.height - totalVSpacing) / CGFloat(rowCount))
        let kanaFontSize = min(max(keyHeight * 0.44, 17), 28)
        let actionFontSize = min(max(keyHeight * 0.34, 14), 19)

        for (index, label) in keyLabels.enumerated() {
            let col = index % columns
            let row = index / columns
            let x = CGFloat(col) * (keyWidth + keySpacing)
            let y = CGFloat(row) * (keyHeight + keySpacing)
            label.frame = CGRect(x: x, y: y, width: keyWidth, height: keyHeight)
            label.font = .systemFont(ofSize: index >= 12 ? actionFontSize : kanaFontSize, weight: .regular)
            label.layer.shadowPath = UIBezierPath(roundedRect: label.bounds, cornerRadius: 8).cgPath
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
        for touch in touches {
            let point = touch.location(in: self)
            guard let keyIndex = keyIndex(at: point) else { continue }
            if activeTouches.values.contains(where: { $0.keyIndex == keyIndex }) {
                continue
            }
            let token = DuplexKeyEngine.initialToken(forKeyIndex: keyIndex)
            let stroke = DuplexStroke(token: token)
            let active = ActiveTouch(keyIndex: keyIndex, startPoint: point, stroke: stroke)
            activeTouches[ObjectIdentifier(touch)] = active
            applyActiveAppearance(at: keyIndex, displayText: keyIndex < 12 ? token : DuplexKeyEngine.keyLabels[keyIndex])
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
        guard active.keyIndex < DuplexKeyEngine.rows.count else { return }
        let dx = Double(point.x - active.startPoint.x)
        let dy = Double(point.y - active.startPoint.y)
        let token = DuplexKeyEngine.flick(
            rowIndex: active.keyIndex,
            dx: dx,
            dy: dy,
            radius: flickRadius
        )
        active.stroke.token = token
        keyLabels[active.keyIndex].text = token
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        for (index, label) in keyLabels.enumerated() {
            if label.frame.insetBy(dx: -2, dy: -2).contains(point) {
                return index
            }
        }
        return nil
    }

    private func applyActiveAppearance(at index: Int, displayText: String) {
        let label = keyLabels[index]
        label.backgroundColor = Self.activeKeyColor
        label.textColor = .white
        label.text = displayText
    }

    private func restoreKeyAppearance(at index: Int) {
        let label = keyLabels[index]
        label.backgroundColor = index >= 12 ? Self.actionKeyBackgroundColor : Self.keyBackgroundColor
        label.textColor = Self.keyTextColor
        label.text = DuplexKeyEngine.keyLabels[index]
    }
}
