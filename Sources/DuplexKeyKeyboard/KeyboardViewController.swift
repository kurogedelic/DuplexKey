// SPDX-License-Identifier: GPL-3.0-only
import UIKit

final class KeyboardViewController: UIInputViewController, DuplexPadViewDelegate {
    private enum LayoutMode: Int {
        case both = 0
        case rightOnly = 1
        case leftOnly = 2
    }

    private let stream = DuplexStream()
    private let topBar = UIView()
    private let nextKeyboardButton = UIButton(type: .system)
    private let previewLabel = UILabel()
    private let modeControl = UISegmentedControl(items: ["両手", "右手", "左手"])
    private let padsContainer = UIView()
    private let leftPad = DuplexPadView()
    private let rightPad = DuplexPadView()

    private var heightConstraint: NSLayoutConstraint?
    private var layoutMode: LayoutMode = .both

    private static let pendingGreen = UIColor(red: 0x00 / 255.0, green: 0x86 / 255.0, blue: 0x6b / 255.0, alpha: 1.0)
    private static let keyboardBackground = UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.systemBackground
            : UIColor(red: 0xe8 / 255.0, green: 0xeb / 255.0, blue: 0xe9 / 255.0, alpha: 1.0)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.keyboardBackground
        view.isMultipleTouchEnabled = true

        setupHeightConstraint()
        setupTopBar()
        setupPads()
        updatePreview()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        nextKeyboardButton.isHidden = !needsInputModeSwitchKey
        updateKeyboardHeight()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        leftPad.cancelAllTouches()
        rightPad.cancelAllTouches()
        stream.reset()
        updatePreview()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateKeyboardHeight()
        layoutTopBarAndPads()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        nextKeyboardButton.isHidden = !needsInputModeSwitchKey
        updatePreview()
    }

    private func setupHeightConstraint() {
        let constraint = view.heightAnchor.constraint(equalToConstant: preferredKeyboardHeight())
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        heightConstraint = constraint
    }

    private func preferredKeyboardHeight() -> CGFloat {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let isCompactHeight = traitCollection.verticalSizeClass == .compact
        if isPad {
            return 320
        }
        return isCompactHeight ? 216 : 276
    }

    private func updateKeyboardHeight() {
        let target = preferredKeyboardHeight()
        if heightConstraint?.constant != target {
            heightConstraint?.constant = target
        }
    }

    private func setupTopBar() {
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        let globeImage = UIImage(systemName: "globe")
        nextKeyboardButton.setImage(globeImage, for: .normal)
        nextKeyboardButton.tintColor = .label
        nextKeyboardButton.accessibilityLabel = "次のキーボード"
        nextKeyboardButton.addTarget(
            self,
            action: #selector(handleInputModeList(from:with:)),
            for: .allTouchEvents
        )
        nextKeyboardButton.isHidden = !needsInputModeSwitchKey
        topBar.addSubview(nextKeyboardButton)

        previewLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        previewLabel.textColor = Self.pendingGreen
        previewLabel.textAlignment = .center
        previewLabel.lineBreakMode = .byTruncatingHead
        topBar.addSubview(previewLabel)

        modeControl.selectedSegmentIndex = LayoutMode.both.rawValue
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        topBar.addSubview(modeControl)
    }

    private func setupPads() {
        padsContainer.backgroundColor = .clear
        padsContainer.isMultipleTouchEnabled = true
        view.addSubview(padsContainer)

        leftPad.delegate = self
        rightPad.delegate = self
        padsContainer.addSubview(leftPad)
        padsContainer.addSubview(rightPad)
    }

    private func layoutTopBarAndPads() {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        let hInset: CGFloat = 8
        let topBarHeight: CGFloat = 38
        topBar.frame = CGRect(x: hInset, y: 4, width: bounds.width - hInset * 2, height: topBarHeight)

        let buttonSize: CGFloat = 34
        nextKeyboardButton.frame = CGRect(x: 0, y: (topBarHeight - buttonSize) / 2, width: buttonSize, height: buttonSize)

        let modeWidth: CGFloat = min(156, max(120, topBar.bounds.width * 0.36))
        modeControl.frame = CGRect(
            x: topBar.bounds.width - modeWidth,
            y: (topBarHeight - 28) / 2,
            width: modeWidth,
            height: 28
        )

        let previewLeft: CGFloat = nextKeyboardButton.isHidden ? 4 : buttonSize + 8
        let previewWidth = max(0, modeControl.frame.minX - previewLeft - 8)
        previewLabel.frame = CGRect(x: previewLeft, y: 0, width: previewWidth, height: topBarHeight)

        let padsTop = topBar.frame.maxY + 4
        let padsBottomInset: CGFloat = 8
        let padsHeight = max(0, bounds.height - padsTop - padsBottomInset)
        padsContainer.frame = CGRect(x: hInset, y: padsTop, width: bounds.width - hInset * 2, height: padsHeight)

        let containerW = padsContainer.bounds.width
        let containerH = padsContainer.bounds.height
        let maxPadWidth: CGFloat = 310

        switch layoutMode {
        case .both:
            leftPad.isHidden = false
            rightPad.isHidden = false
            let minGap: CGFloat = containerW >= 420 ? 14 : 8
            let padWidth = min(floor((containerW - minGap) / 2), maxPadWidth)
            leftPad.frame = CGRect(x: 0, y: 0, width: padWidth, height: containerH)
            rightPad.frame = CGRect(x: containerW - padWidth, y: 0, width: padWidth, height: containerH)
        case .rightOnly:
            leftPad.isHidden = true
            rightPad.isHidden = false
            let padWidth = min(containerW, maxPadWidth)
            rightPad.frame = CGRect(x: containerW - padWidth, y: 0, width: padWidth, height: containerH)
        case .leftOnly:
            leftPad.isHidden = false
            rightPad.isHidden = true
            let padWidth = min(containerW, maxPadWidth)
            leftPad.frame = CGRect(x: 0, y: 0, width: padWidth, height: containerH)
        }
    }

    @objc private func modeChanged() {
        leftPad.cancelAllTouches()
        rightPad.cancelAllTouches()
        layoutMode = LayoutMode(rawValue: modeControl.selectedSegmentIndex) ?? .both
        layoutTopBarAndPads()
    }

    // MARK: - DuplexPadViewDelegate

    func padView(_ padView: DuplexPadView, didBegin stroke: DuplexStroke) {
        stream.begin(stroke)
        updatePreview()
    }

    func padView(_ padView: DuplexPadView, didUpdate stroke: DuplexStroke) {
        updatePreview()
    }

    func padView(_ padView: DuplexPadView, didFinish stroke: DuplexStroke, cancel: Bool) {
        let committedTokens = stream.finish(stroke, cancel: cancel)
        if !committedTokens.isEmpty {
            applyCommittedTokens(committedTokens)
        }
        updatePreview()
    }

    private func applyCommittedTokens(_ tokens: [String]) {
        let context = textDocumentProxy.documentContextBeforeInput ?? ""
        let edit = DuplexKeyEngine.computeEdit(contextBeforeInput: context, tokens: tokens)
        if edit.deleteBackwardCount > 0 {
            for _ in 0..<edit.deleteBackwardCount {
                textDocumentProxy.deleteBackward()
            }
        }
        if !edit.insertText.isEmpty {
            textDocumentProxy.insertText(edit.insertText)
        }
    }

    private func updatePreview() {
        let context = textDocumentProxy.documentContextBeforeInput ?? ""
        let pendingText = stream.pendingPreview(contextBeforeInput: context)
        previewLabel.text = pendingText
    }
}
