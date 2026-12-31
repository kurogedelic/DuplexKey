// SPDX-License-Identifier: GPL-3.0-only
import UIKit
import KanaKanjiConverterModuleWithDefaultDictionary

final class KeyboardViewController: UIInputViewController, DuplexPadViewDelegate {
    private let stream = DuplexStream()
    private let left = DuplexPadView()
    private let right = DuplexPadView()
    private let globe = UIButton(type: .system)
    private let layoutButton = UIButton(type: .system)
    private let bar = UIScrollView()
    private let strip = UIStackView()
    private var layout = UIDevice.current.userInterfaceIdiom == .pad ? 1 : 0
    private var height: NSLayoutConstraint?
    private var reading = ""
    private var candidates: [String] = []
    private var selection: Int?
    private var search: Task<Void, Never>?
    private lazy var converter = KanaKanjiConverter()
    private lazy var options = ConvertRequestOptions.withDefaultDictionary(
        requireJapanesePrediction: true, requireEnglishPrediction: false,
        keyboardLanguage: .ja_JP, learningType: .nothing,
        memoryDirectoryURL: .documentsDirectory, sharedContainerURL: .documentsDirectory,
        metadata: .init(versionString: "DuplexKey")
    )

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 0.13, alpha: 1)
                : UIColor(red: 0.82, green: 0.84, blue: 0.87, alpha: 1)
        }
        let constraint = view.heightAnchor.constraint(equalToConstant: preferredHeight)
        constraint.priority = .init(999)
        constraint.isActive = true
        height = constraint
        for pad in [left, right] {
            pad.delegate = self
            view.addSubview(pad)
        }
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.accessibilityLabel = "次のキーボード"
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        layoutButton.setImage(UIImage(systemName: "keyboard"), for: .normal)
        layoutButton.accessibilityLabel = "配列を選択"
        layoutButton.showsMenuAsPrimaryAction = true
        updateMenu()
        for button in [globe, layoutButton] {
            button.tintColor = .label
            view.addSubview(button)
        }
        view.addSubview(bar)
        bar.showsHorizontalScrollIndicator = false
        bar.addSubview(strip)
        strip.translatesAutoresizingMaskIntoConstraints = false
        let guide = bar.contentLayoutGuide
        NSLayoutConstraint.activate([
            strip.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            strip.topAnchor.constraint(equalTo: guide.topAnchor),
            strip.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            strip.heightAnchor.constraint(equalTo: bar.frameLayoutGuide.heightAnchor)
        ])
    }

    private var preferredHeight: CGFloat {
        if UIDevice.current.userInterfaceIdiom == .pad { return 320 }
        return traitCollection.verticalSizeClass == .compact ? 204 : 264
    }

    private func updateMenu() {
        let titles = ["標準", "両手", "右手", "左手"]
        layoutButton.menu = UIMenu(children: titles.enumerated().map { index, name in
            UIAction(title: name, state: index == layout ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.left.cancelAllTouches()
                self.right.cancelAllTouches()
                self.layout = index
                self.updateMenu()
                self.view.setNeedsLayout()
            }
        })
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if height?.constant != preferredHeight { height?.constant = preferredHeight }
        let frame = view.bounds.inset(by: view.safeAreaInsets)
        let w = frame.width
        guard w > 0 else { return }
        let h: CGFloat = frame.height < 220 ? 36 : 44
        globe.isHidden = !needsInputModeSwitchKey
        globe.frame = CGRect(x: frame.minX, y: frame.minY, width: h, height: h)
        layoutButton.frame = CGRect(x: frame.maxX - h, y: frame.minY, width: h, height: h)
        let inset: CGFloat = globe.isHidden ? 3 : h
        bar.frame = CGRect(x: frame.minX + inset, y: frame.minY, width: max(0, w - inset - h), height: h)
        let area = CGRect(x: frame.minX + 3, y: frame.minY + h, width: w - 6, height: max(0, frame.height - h - 4))
        left.isHidden = layout == 0 || layout == 2
        right.isHidden = layout == 3
        let width = layout == 1 ? min(400, (area.width - 6) / 2) : min(340, area.width * 0.84)
        left.frame = CGRect(origin: area.origin, size: CGSize(width: width, height: area.height))
        right.frame = layout == 0 ? area : CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
    }

    override func viewWillDisappear(_ animated: Bool) {
        left.cancelAllTouches()
        right.cancelAllTouches()
        stream.reset()
        commit()
        super.viewWillDisappear(animated)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        view.setNeedsLayout()
        validateContext()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        validateContext()
    }

    private var marked = ""
    private var editingProxy = false
    private func validateContext() {
        guard !editingProxy, !marked.isEmpty else { return }
        if textDocumentProxy.selectedText?.isEmpty == false ||
            textDocumentProxy.documentContextBeforeInput?.hasSuffix(marked) != true {
            clearState()
        }
    }

    private func mark(_ text: String) {
        editingProxy = true
        defer { editingProxy = false }
        marked = text
        textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
    }

    private func clearState() {
        search?.cancel()
        reading = ""
        marked = ""
        selection = nil
        candidates = []
        showCandidates()
    }

    private func commit(_ replacement: String? = nil) {
        guard !reading.isEmpty else { return }
        if let replacement { mark(replacement) }
        textDocumentProxy.unmarkText()
        clearState()
    }

    private func showCandidates() {
        for pad in [left, right] where pad.composing != !reading.isEmpty {
            pad.composing = !reading.isEmpty
        }
        strip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        bar.contentOffset = .zero
        for (index, text) in candidates.enumerated() {
            var config = UIButton.Configuration.plain()
            config.title = text
            config.baseForegroundColor = selection == index ? .systemBlue : .label
            config.contentInsets = .init(top: 0, leading: 12, bottom: 0, trailing: 12)
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                self?.commit(text)
            })
            button.titleLabel?.numberOfLines = 1
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            strip.addArrangedSubview(button)
        }
        if let selection {
            bar.layoutIfNeeded()
            bar.scrollRectToVisible(strip.arrangedSubviews[selection].frame, animated: false)
        }
    }

    private func convert() {
        guard !reading.isEmpty, selection == nil else { return }
        var input = ComposingText()
        input.insertAtCursorPosition(reading, inputStyle: .direct)
        let result = converter.requestCandidates(input, options: options)
        let katakana = reading.applyingTransform(.hiraganaToKatakana, reverse: false) ?? reading
        var seen = Set<String>()
        candidates = (result.mainResults.prefix(12).map { $0.text } + [reading, katakana])
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        showCandidates()
    }

    private func revise(_ value: String) {
        search?.cancel()
        reading = value
        selection = nil
        mark(value)
        if value.isEmpty {
            textDocumentProxy.unmarkText()
            clearState()
            return
        }
        candidates = [value]
        showCandidates()
        search = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled else { return }
            self?.convert()
        }
    }

    func padView(_ padView: DuplexPadView, didBegin stroke: DuplexStroke) { stream.begin(stroke) }
    func padView(_ padView: DuplexPadView, didUpdate stroke: DuplexStroke) {}
    func padView(_ padView: DuplexPadView, didFinish stroke: DuplexStroke, cancel: Bool) {
        let tokens = stream.finish(stroke, cancel: cancel)
        if stream.pending.isEmpty { stream.reset() }
        for token in tokens { handle(token) }
    }

    private func handle(_ token: String) {
        if let mode = KanaGrid.modes.firstIndex(of: token) {
            commit()
            for pad in [left, right] { pad.uppercase = false; pad.mode = mode }
        } else if token == "⇧" {
            let shifted = !right.uppercase
            for pad in [left, right] { pad.uppercase = shifted }
        } else if token == "⌫" {
            if selection != nil { revise(reading) }
            else if reading.isEmpty { textDocumentProxy.deleteBackward() }
            else { revise(String(reading.dropLast())) }
        } else if !reading.isEmpty && token == " " {
            search?.cancel()
            if selection == nil { convert() }
            let next = ((selection ?? -1) + 1) % candidates.count
            selection = next
            mark(candidates[next])
            showCandidates()
        } else if !reading.isEmpty && token == "\n" {
            commit()
        } else if token == "゛" {
            if !reading.isEmpty { revise(DuplexKeyEngine.apply(reading, token: token)) }
        } else if token.unicodeScalars.allSatisfy({ (0x3041...0x3096).contains($0.value) || $0.value == 0x30FC }) {
            if selection != nil || reading.count >= 64 { commit() }
            revise(reading + token)
        } else {
            commit()
            textDocumentProxy.insertText(token)
        }
    }
}
