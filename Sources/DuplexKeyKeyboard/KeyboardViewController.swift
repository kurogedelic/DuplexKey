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
    private let toolbar = UIStackView()
    private let undoKey = UIButton(type: .system)
    private let spaceKey = UIButton(type: .system)
    private let deleteKey = UIButton(type: .system)
    private let returnKey = UIButton(type: .system)
    private var split: Bool { layout == 1 || layout == 4 }
    private let backward = UIButton(type: .system)
    private let forward = UIButton(type: .system)
    private var repeatTask: Task<Void, Never>?
    private var unpaired: [(stroke: DuplexStroke, left: Bool)] = []
    private var pairs: [ObjectIdentifier: ThumbChord] = [:]
    private var recent = RecentChoices()
    private struct LastConversion {
        let document: UUID
        let before: String
        let after: String?
        let inserted: String
        let clause: LiveClause
    }
    private var lastConversion: LastConversion?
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
    private var dictionaryResults: [Candidate] = []
    private var followUps: [String] = []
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
        if let saved = UserDefaults.standard.object(forKey: "layout") as? Int, (0...4).contains(saved) { layout = saved }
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
        setupToolbar()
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
        if let saved = UserDefaults.standard.object(forKey: "layout") as? Int, (0...4).contains(saved) {
            layout = saved
        }
        view.setNeedsLayout()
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

    private func setupToolbar() {
        toolbar.axis = .horizontal
        toolbar.distribution = .fillEqually
        view.addSubview(toolbar)
        for (button, label, token) in [(undoKey, "読みへ戻す", "undo"), (spaceKey, "空白", " ")] {
            button.accessibilityLabel = label
            button.tintColor = .label
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.tick()
                if token == "undo" { self.restoreReading() }
                else { self.handle(token) }
            }, for: .touchUpInside)
            toolbar.addArrangedSubview(button)
        }
        undoKey.setImage(UIImage(systemName: "arrow.uturn.backward"), for: .normal)
        deleteKey.setImage(UIImage(systemName: "delete.left"), for: .normal)
        backward.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        forward.setImage(UIImage(systemName: "chevron.right"), for: .normal)
        for (button, title) in [(deleteKey, "削除"), (returnKey, "確定"), (backward, "カーソルを左へ"), (forward, "カーソルを右へ")] {
            button.accessibilityLabel = title
            button.tintColor = .label
            button.setTitleColor(.label, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 15)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.layer.cornerRadius = 10
            button.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.23, alpha: 1) : UIColor(white: 0.74, alpha: 1) }
            view.addSubview(button)
            button.addTarget(self, action: #selector(sideDown(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(sideUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        }
        for direction: UISwipeGestureRecognizer.Direction in [.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipeToolbar(_:)))
            swipe.direction = direction
            swipe.delaysTouchesEnded = true
            toolbar.addGestureRecognizer(swipe)
        }
        updateToolbar()
    }

    @objc private func sideDown(_ button: UIButton) {
        sideUp()
        tick()
        let token = button === deleteKey ? "⌫" : button === returnKey ? "\n" : button === backward ? "cursorLeft" : "cursorRight"
        enqueueControl(token)
        guard button !== returnKey else { return }
        repeatTask = Task { @MainActor [weak self, weak button] in
            try? await Task.sleep(nanoseconds: 410_000_000)
            while !Task.isCancelled, button?.isTracking == true {
                self?.enqueueControl(token)
                try? await Task.sleep(nanoseconds: 95_000_000)
            }
        }
    }

    @objc private func sideUp() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    private func enqueueControl(_ token: String) {
        let stroke = DuplexStroke(token: token)
        stream.begin(stroke)
        drain(stroke, cancel: false)
    }

    private func updateToolbar() {
        let composing = !reading.isEmpty
        spaceKey.setTitle(composing ? "変換" : "空白", for: .normal)
        returnKey.setTitle(composing ? "確定" : "改行", for: .normal)
        spaceKey.accessibilityLabel = spaceKey.currentTitle
        returnKey.accessibilityLabel = returnKey.currentTitle
        undoKey.isEnabled = composing || lastConversion != nil

    }

    @objc private func swipeToolbar(_ sender: UISwipeGestureRecognizer) {
        if sender.direction == .down { restoreReading() }
        else if sender.direction == .up { commit(predict: true) }
        else if reading.isEmpty {
            lastConversion = nil
            followUps = []
            showCandidates()
            textDocumentProxy.adjustTextPosition(byCharacterOffset: sender.direction == .left ? -1 : 1)
        } else {
            cycleCandidate(sender.direction == .left ? 1 : -1)
        }
    }

    private func cycleCandidate(_ step: Int) {
        search?.cancel()
        if selection == nil { convert() }
        guard !candidates.isEmpty else { return }
        let shownIndex = current.display == reading ? nil : candidates.firstIndex(of: current.display)
        let origin = selection ?? shownIndex ?? (step > 0 ? -1 : 0)
        let next = (origin + step + candidates.count) % candidates.count
        selection = next
        current.display = candidates[next]
        mark(prefix + current.visible)
        showCandidates()
    }

    private func restoreReading() {
        search?.cancel()
        search = nil
        if reading.isEmpty {
            guard let saved = lastConversion else { return }
            lastConversion = nil
            updateToolbar()
            // Never erase text after a cursor move, selection or change of field.
            guard textDocumentProxy.documentIdentifier == saved.document,
                  textDocumentProxy.selectedText?.isEmpty != false,
                  textDocumentProxy.documentContextBeforeInput == saved.before,
                  textDocumentProxy.documentContextAfterInput == saved.after,
                  saved.before.hasSuffix(saved.inserted) else { return }
            for _ in saved.inserted { textDocumentProxy.deleteBackward() }
            current = saved.clause
            candidates = [reading, current.display]
        }
        current.display = reading
        selection = nil
        mark(prefix + current.visible)
        showCandidates()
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
        for (index, title) in [(0,"標準"), (1,"両手"), (4,"同時"), (2,"右手"), (3,"左手")] {
            var config = UIButton.Configuration.plain()
            config.title = title
            config.baseForegroundColor = layout == index ? .systemBlue : .label
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.left.cancelAllTouches()
                self.right.cancelAllTouches()
                self.layout = index
                if index == 1 || index == 4 {
                    for pad in [self.left, self.right] { pad.mode = 2; pad.uppercase = false }
                }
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
        let start = globe.isHidden ? frame.minX + 6 : globe.frame.maxX
        toolbar.frame = CGRect(x: start, y: frame.maxY - footer, width: max(0, layoutButton.frame.minX - start), height: footer)
        for pad in [left, right] { pad.kanaOnly = split }
        right.vowelPad = layout == 4
        let inset = w * 14 / 1206
        var area = CGRect(x: frame.minX + inset, y: frame.minY + h, width: w - 2 * inset,
                          height: max(0, frame.height - h - footer - 3.5))
        left.isHidden = layout == 0 || layout == 2
        right.isHidden = layout == 3
        for key in [deleteKey, returnKey, backward, forward] { key.isHidden = !split }
        if split {
            let rail = min(62, max(42, area.width * 0.115))
            let half = area.height / 2
            for (key, x, y) in [(deleteKey, area.minX, area.minY), (returnKey, area.maxX - rail, area.minY),
                                 (backward, area.minX, area.minY + half), (forward, area.maxX - rail, area.minY + half)] {
                key.frame = CGRect(x: x, y: y, width: rail, height: half).insetBy(dx: 1.5, dy: 3.5)
            }
            area = area.insetBy(dx: rail, dy: 0)
        }
        let width = split ? min(400, (area.width - 6) / 2) : min(340, area.width * 0.84)
        left.frame = CGRect(origin: area.origin, size: CGSize(width: width, height: area.height))
        right.frame = layout == 0 ? area : CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
    }

    override func viewWillDisappear(_ animated: Bool) {
        left.cancelAllTouches()
        right.cancelAllTouches()
        stream.reset()
        commit()
        lastConversion = nil
        recent = RecentChoices()
        followUps = []
        showCandidates()
        sideUp()
        unpaired.removeAll()
        pairs.removeAll()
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
        dictionaryResults = []
        followUps = []
        showCandidates()
    }

    private func commit(_ replacement: String? = nil, predict: Bool = false) {
        guard !reading.isEmpty else { return }
        if let replacement { mark(prefix + replacement + current.suffix) }
        else if search != nil && selection == nil { search?.cancel(); convert() }
        let output = replacement ?? current.display
        if replacement != nil || selection != nil {
            recent.remember(ReadingHints.normalize(reading), output)
        }
        let source = predict && current.suffix.isEmpty ? dictionaryResults.first { $0.text == output } : nil
        var saved = current
        saved.display = output
        textDocumentProxy.unmarkText()
        lastConversion = nil
        if output != reading, !saved.visible.isEmpty, saved.visible.count <= 64,
           let context = textDocumentProxy.documentContextBeforeInput, context.hasSuffix(saved.visible) {
            lastConversion = LastConversion(document: textDocumentProxy.documentIdentifier, before: context,
                after: textDocumentProxy.documentContextAfterInput, inserted: saved.visible, clause: saved)
        }
        clearState()
        if let source {
            var seen = Set<String>()
            let next = converter.requestPostCompositionPredictionCandidates(leftSideCandidate: source, options: options)
            for item in next {
                guard case .additional = item.type, !item.text.isEmpty, seen.insert(item.text).inserted else { continue }
                followUps.append(item.text)
                if followUps.count == 6 { break }
            }
            showCandidates()
        }
    }

    private func showCandidates() {
        choosingLayout = false
        updateToolbar()
        for pad in [left, right] where pad.composing != !reading.isEmpty {
            pad.composing = !reading.isEmpty
        }
        strip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        bar.contentOffset = .zero
        let isNext = reading.isEmpty
        let items = isNext ? followUps : candidates
        for (index, text) in items.enumerated() {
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
                guard let self else { return }
                if isNext {
                    guard self.reading.isEmpty, self.followUps.contains(text) else { return }
                    self.lastConversion = nil
                    self.clearState()
                    self.textDocumentProxy.insertText(text)
                } else {
                    self.commit(text, predict: true)
                }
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
        dictionaryResults = Array(result.mainResults.prefix(12))
        let key = ReadingHints.normalize(reading)
        let hints = recent.ranked(key) + (shortcuts[key] ?? []) + ReadingHints.suggestions(key)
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
        dictionaryResults = []
        followUps = []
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
        guard layout == 4 else { return }
        let isLeft = padView === left
        if let index = unpaired.lastIndex(where: { $0.left != isLeft }) {
            let other = unpaired[index].stroke
            if let pair = ThumbChord(first: other, second: stroke,
                                     left: isLeft ? stroke.token : other.token,
                                     right: isLeft ? other.token : stroke.token) {
                unpaired.remove(at: index)
                pairs[ObjectIdentifier(other)] = pair
                pairs[ObjectIdentifier(stroke)] = pair
                return
            }
        }
        unpaired.append((stroke, isLeft))
    }
    func padView(_ padView: DuplexPadView, didUpdate stroke: DuplexStroke) {}
    func padView(_ padView: DuplexPadView, didFinish stroke: DuplexStroke, cancel: Bool) {
        unpaired.removeAll { $0.stroke === stroke }
        if let pair = pairs.removeValue(forKey: ObjectIdentifier(stroke)) {
            if pair.finish(stroke, cancel: cancel) {
                drain(pair.first, cancel: false)
                drain(pair.second, cancel: false)
            }
        } else {
            drain(stroke, cancel: cancel)
        }
    }

    private func drain(_ stroke: DuplexStroke, cancel: Bool) {
        let tokens = stream.finish(stroke, cancel: cancel)
        if stream.pending.isEmpty { stream.reset() }
        for token in tokens { handle(token) }
    }

    private func handle(_ token: String) {
        if !followUps.isEmpty { followUps = []; showCandidates() }
        if lastConversion != nil { lastConversion = nil; updateToolbar() }
        if choosingLayout { showCandidates() }
        if token == "cursorLeft" || token == "cursorRight" {
            commit()
            lastConversion = nil
            updateToolbar()
            textDocumentProxy.adjustTextPosition(byCharacterOffset: token == "cursorLeft" ? -1 : 1)
        } else if let mode = KanaGrid.modes.firstIndex(of: token) {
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
            cycleCandidate(1)
        } else if !reading.isEmpty && token == "\n" {
            commit(predict: true)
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
