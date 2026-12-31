// SPDX-License-Identifier: GPL-3.0-only
import UIKit
import KanaKanjiConverterModuleWithDefaultDictionary

private final class ClickInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

final class KeyboardViewController: UIInputViewController, DuplexPadViewDelegate {
    private let stream = DuplexStream()
    private let left = DuplexPadView()
    private let right = DuplexPadView()
    private let globe = UIButton(type: .system)
    private var shortcuts: [String: [String]] = [:]
    private var choosingLayout = false
    private let bar = UIScrollView()
    private let strip = UIStackView()
    private var layout = UIDevice.current.userInterfaceIdiom == .pad ? 1 : 0
    private var height: NSLayoutConstraint?
    private var previous: [LiveClause] = []
    private var current = LiveClause()
    private var reading: String { current.kana }
    private var prefix: String { previous.map { $0.visible }.joined() }
    private let layoutButton = UIButton(type: .system)
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private var clicks = UserDefaults.standard.object(forKey: "clicks") as? Bool ?? true
    private var vibration = UserDefaults.standard.object(forKey: "vibration") as? Bool ?? true

    override func loadView() {
        view = ClickInputView(frame: .zero, inputViewStyle: .keyboard)
    }

    private func tick() {
        if clicks { UIDevice.current.playInputClick() }
        if vibration && hasFullAccess { feedback.impactOccurred(intensity: 0.65) }
    }
    private var candidates: [String] = []
    private var selection: Int?
    private var search: Task<Void, Never>?
    private lazy var converter = KanaKanjiConverter()
    private lazy var options = ConvertRequestOptions.withDefaultDictionary(
        requireJapanesePrediction: true, requireEnglishPrediction: false,
        keyboardLanguage: .ja_JP, learningType: .nothing,
        memoryDirectoryURL: .documentsDirectory, sharedContainerURL: .documentsDirectory,
        metadata: .init(appVersionString: "DuplexKey")
    )

    override func viewDidLoad() {
        super.viewDidLoad()
        if let saved = UserDefaults.standard.object(forKey: "layout") as? Int, (0...3).contains(saved) { layout = saved }
        view.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 32 / 255.0, alpha: 1)
                : UIColor(red: 0.82, green: 0.84, blue: 0.87, alpha: 1)
        }
        let constraint = view.heightAnchor.constraint(equalToConstant: preferredHeight)
        constraint.priority = .init(999)
        constraint.isActive = true
        height = constraint
        for pad in [left, right] {
            pad.delegate = self
            pad.onLayoutRequest = { [weak self] in self?.showLayouts() }
            view.addSubview(pad)
        }
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.accessibilityLabel = "次のキーボード"
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globe.tintColor = .label
        view.addSubview(globe)
        layoutButton.setImage(UIImage(systemName: "keyboard"), for: .normal)
        layoutButton.tintColor = .secondaryLabel
        layoutButton.accessibilityLabel = "配列・両手・音と振動"
        layoutButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.choosingLayout { self.convertOrRefresh() } else { self.showLayouts() }
        }, for: .touchUpInside)
        view.addSubview(layoutButton)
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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        requestSupplementaryLexicon { [weak self] lexicon in
            var entries: [String: [String]] = [:]
            for item in lexicon.entries where !item.userInput.isEmpty && !item.documentText.isEmpty
                && item.userInput != item.documentText {
                let key = ReadingHints.normalize(item.userInput)
                entries[key, default: []].append(item.documentText)
            }
            Task { @MainActor [weak self, entries] in
                self?.shortcuts = entries
            }
        }
    }

    private var preferredHeight: CGFloat {
        if UIDevice.current.userInterfaceIdiom == .pad { return 354 }
        return (traitCollection.verticalSizeClass == .compact ? 208 : 278) + 44
    }

    private func showLayouts() {
        search?.cancel()
        choosingLayout = true
        strip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        bar.contentOffset = .zero
        for (index, title) in ["標準", "両手", "右手", "左手"].enumerated() {
            var config = UIButton.Configuration.plain()
            config.title = title
            config.baseForegroundColor = layout == index ? .systemBlue : .label
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.layout = index
                UserDefaults.standard.set(index, forKey: "layout")
                self.view.setNeedsLayout()
                if self.reading.isEmpty { self.showCandidates() } else { self.convertOrRefresh() }
            })
            strip.addArrangedSubview(button)
        }
        for sound in [true, false] {
            let button = UIButton(type: .system)
            let enabled = sound ? clicks : vibration && hasFullAccess
            button.tintColor = enabled ? .systemBlue : .secondaryLabel
            button.setImage(UIImage(systemName: sound ? "speaker.wave.2" : "iphone.radiowaves.left.and.right"), for: .normal)
            button.accessibilityLabel = sound ? "打鍵音" : "振動"
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                if sound { self.clicks.toggle() }
                else if self.hasFullAccess { self.vibration.toggle() }
                else {
                    let hint = UILabel()
                    hint.text = "振動には設定でフルアクセスを許可"
                    hint.textColor = .secondaryLabel
                    hint.font = .systemFont(ofSize: 15)
                    self.strip.arrangedSubviews.forEach { $0.removeFromSuperview() }
                    self.strip.addArrangedSubview(hint)
                    self.bar.contentOffset = .zero
                    return
                }
                UserDefaults.standard.set(self.clicks, forKey: "clicks")
                UserDefaults.standard.set(self.vibration, forKey: "vibration")
                self.showLayouts()
                self.tick()
            }, for: .touchUpInside)
            strip.addArrangedSubview(button)
        }
    }

    private func convertOrRefresh() {
        if selection == nil && !reading.isEmpty { convert() } else { showCandidates() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if height?.constant != preferredHeight { height?.constant = preferredHeight }
        let frame = view.bounds.inset(by: view.safeAreaInsets)
        let w = frame.width
        guard w > 0 else { return }
        globe.isHidden = !needsInputModeSwitchKey
        let footer: CGFloat = 44
        let top: CGFloat = frame.height - footer < 220 ? 4 : 7
        let h: CGFloat = (frame.height - footer < 220 ? 36 : 51.5) + top
        globe.frame = CGRect(x: frame.minX + 16, y: frame.maxY - footer, width: 52, height: footer)
        bar.frame = CGRect(x: frame.minX + 5, y: frame.minY + top, width: max(0, w - 10), height: h - top)
        layoutButton.frame = CGRect(x: frame.maxX - 68, y: frame.maxY - footer, width: 52, height: footer)
        let inset = w * 14 / 1206
        let area = CGRect(x: frame.minX + inset, y: frame.minY + h, width: w - 2 * inset,
                          height: max(0, frame.height - h - footer - 3.5))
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
        search = nil
        previous.removeAll()
        current = LiveClause()
        marked = ""
        selection = nil
        candidates = []
        showCandidates()
    }

    private func commit(_ replacement: String? = nil) {
        guard !reading.isEmpty else { return }
        if let replacement { mark(prefix + replacement + current.suffix) }
        else if search != nil && selection == nil { search?.cancel(); convert() }
        textDocumentProxy.unmarkText()
        clearState()
    }

    private func showCandidates() {
        choosingLayout = false
        for pad in [left, right] where pad.composing != !reading.isEmpty {
            pad.composing = !reading.isEmpty
        }
        strip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        bar.contentOffset = .zero
        for (index, text) in candidates.enumerated() {
            var config = UIButton.Configuration.plain()
            config.title = text + current.suffix
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var result = attributes
                result.font = .systemFont(ofSize: 21)
                return result
            }
            config.baseForegroundColor = selection == index ? .systemBlue : .label
            config.contentInsets = .init(top: 0, leading: 12, bottom: 0, trailing: 12)
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                self?.tick()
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
        search = nil
        let key = ReadingHints.normalize(reading)
        let hints = (shortcuts[key] ?? []) + ReadingHints.suggestions(key)
        current.display = ReadingHints.preferred(key) ?? LiveClause.exact(reading, results: result.mainResults.prefix(12).map {
            (text: $0.text, ruby: $0.data.map { $0.ruby }.joined())
        })
        let live = prefix + current.visible
        if live != marked { mark(live) }
        let katakana = reading.applyingTransform(.hiraganaToKatakana, reverse: false) ?? reading
        var seen = Set<String>()
        let dictionary = result.mainResults.prefix(12).map { $0.text }
        candidates = (hints + dictionary + [reading, katakana])
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        showCandidates()
    }

    private func revise(_ value: String) {
        search?.cancel()
        search = nil
        selection = nil
        current.revise(to: value)
        if value.isEmpty {
            if let last = previous.popLast() {
                current = last
            } else {
                mark("")
                textDocumentProxy.unmarkText()
                clearState()
                return
            }
        }
        mark(prefix + current.visible)
        candidates = [reading]
        showCandidates()
        search = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 65_000_000)
            guard !Task.isCancelled else { return }
            self?.convert()
        }
    }

    func padView(_ padView: DuplexPadView, didBegin stroke: DuplexStroke) {
        tick()
        stream.begin(stroke)
    }
    func padView(_ padView: DuplexPadView, didUpdate stroke: DuplexStroke) {}
    func padView(_ padView: DuplexPadView, didFinish stroke: DuplexStroke, cancel: Bool) {
        let tokens = stream.finish(stroke, cancel: cancel)
        if stream.pending.isEmpty { stream.reset() }
        for token in tokens { handle(token) }
    }

    private func handle(_ token: String) {
        if choosingLayout { showCandidates() }
        if let mode = KanaGrid.modes.firstIndex(of: token) {
            commit()
            for pad in [left, right] { pad.uppercase = false; pad.mode = mode }
        } else if token == "⇧" {
            let shifted = !right.uppercase
            for pad in [left, right] { pad.uppercase = shifted }
        } else if token == "⌫" {
            if !current.suffix.isEmpty {
                current.deleteLast()
                mark(prefix + current.visible)
                showCandidates()
            } else if selection != nil { revise(reading) }
            else if reading.isEmpty { textDocumentProxy.deleteBackward() }
            else { revise(String(reading.dropLast())) }
        } else if !reading.isEmpty && token == " " {
            search?.cancel()
            if selection == nil { convert() }
            let next = ((selection ?? -1) + 1) % candidates.count
            selection = next
            current.display = candidates[next]
            mark(prefix + current.visible)
            showCandidates()
        } else if !reading.isEmpty && token == "\n" {
            commit()
        } else if !reading.isEmpty && LiveClause.punctuation(token) {
            current.suffix += token
            mark(prefix + current.visible)
            showCandidates()
        } else if token == "゛" {
            if !reading.isEmpty { revise(DuplexKeyEngine.apply(reading, token: token)) }
            else { textDocumentProxy.insertText("^_^") }
        } else if token.unicodeScalars.allSatisfy({ (0x3041...0x3096).contains($0.value) || $0.value == 0x30FC }) {
            if prefix.count + reading.count + current.suffix.count >= 64 {
                commit()
            } else if !current.suffix.isEmpty {
                if search != nil && selection == nil { search?.cancel(); convert() }
                previous.append(current)
                current = LiveClause()
            } else if selection != nil { commit() }
            revise(reading + token)
        } else {
            commit()
            textDocumentProxy.insertText(token)
        }
    }
}
