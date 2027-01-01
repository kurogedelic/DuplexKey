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
    private let bottomRow = DuplexBottomRowView()
    private let settingsButton = UIButton(type: .system)
    private let deleteKey = UIButton(type: .system)
    private let returnKey = UIButton(type: .system)
    private var split: Bool { layout == 1 || layout == 4 }
    private let backward = UIButton(type: .system)
    private let forward = UIButton(type: .system)
    private var repeatTask: Task<Void, Never>?
    private var repeatingControl = false
    private var spaceCursor: SpaceCursorTracker?
    private var spaceCursorPad: DuplexPadView?
    private var suppressSharedSpaceTap = false
    private lazy var sharedSpaceHold: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(holdSharedSpace(_:)))
        gesture.minimumPressDuration = SpaceCursorTracker.holdDelay
        gesture.allowableMovement = CGFloat(SpaceCursorTracker.movementTolerance)
        gesture.numberOfTouchesRequired = 1
        gesture.cancelsTouchesInView = true
        return gesture
    }()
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
        settingsButton.setImage(UIImage(systemName: "gearshape"), for: .normal)
        settingsButton.tintColor = .label
        settingsButton.accessibilityLabel = "設定"
        settingsButton.showsMenuAsPrimaryAction = true
        settingsButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.settingsElements() ?? [])
            }
        ])
        settingsButton.layer.cornerRadius = 10
        settingsButton.backgroundColor = Self.gearFill
        view.addSubview(settingsButton)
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
        lastGeometry = nil
        if let saved = UserDefaults.standard.object(forKey: "layout") as? Int, (0...4).contains(saved) {
            layout = saved
        }
        view.setNeedsLayout()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Query the extension host only after connection, never during layout.
        let needsGlobe = needsInputModeSwitchKey
        if needsGlobe != showsGlobe {
            showsGlobe = needsGlobe
            view.setNeedsLayout()
        }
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
        for pad in [bottomRow.leftWa, bottomRow.rightWa, bottomRow.rightMark] {
            pad.delegate = self
            view.addSubview(pad)
        }
        for pad in [left, right] {
            pad.onSettingsRequest = { [weak self] in self?.showLayouts() }
        }
        view.addSubview(bottomRow)
        for (button, token) in [(bottomRow.leftMark, "゛"), (bottomRow.space, " ")] {
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                if button === self.bottomRow.space {
                    if self.suppressSharedSpaceTap {
                        self.suppressSharedSpaceTap = false
                        return
                    }
                }
                self.tick()
                self.enqueueControl(token)
            }, for: .touchUpInside)
        }
        bottomRow.space.addAction(UIAction { [weak self] _ in
            self?.suppressSharedSpaceTap = false
        }, for: .touchDown)
        bottomRow.space.addGestureRecognizer(sharedSpaceHold)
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
            bar.addGestureRecognizer(swipe)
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
                self?.repeatingControl = true
                self?.enqueueControl(token)
                self?.repeatingControl = false
                try? await Task.sleep(nanoseconds: 95_000_000)
            }
        }
    }

    @objc private func sideUp() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    @objc private func holdSharedSpace(_ gesture: UILongPressGestureRecognizer) {
        let x = Double(gesture.location(in: nil).x)
        switch gesture.state {
        case .began:
            suppressSharedSpaceTap = true
            if spaceCursor == nil {
                beginSpaceCursor(x: x, pad: nil)
            }
        case .changed:
            if spaceCursorPad == nil { moveSpaceCursor(toX: x) }
        case .ended:
            if spaceCursorPad == nil {
                moveSpaceCursor(toX: x)
                endSpaceCursor()
            }
            releaseSharedSpaceSuppression()
        case .cancelled, .failed:
            if spaceCursorPad == nil { endSpaceCursor() }
            releaseSharedSpaceSuppression()
        default:
            break
        }
    }

    private func releaseSharedSpaceSuppression() {
        // Let any button action from this release see the flag, then clear it
        // so a later VoiceOver activation still performs a normal tap.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let state = self.sharedSpaceHold.state
            if state != .began && state != .changed {
                self.suppressSharedSpaceTap = false
            }
        }
    }

    func padView(_ padView: DuplexPadView, space stroke: DuplexStroke, cursor event: SpaceCursorEvent) -> Bool {
        switch event {
        case .begin(let x):
            guard spaceCursor == nil else { return false }
            unpaired.removeAll { $0.stroke === stroke }
            let tokens = stream.discard(stroke)
            if stream.pending.isEmpty { stream.reset() }
            for token in tokens { handle(token) }
            beginSpaceCursor(x: x, pad: padView)
            return true
        case .move(let x):
            if spaceCursorPad === padView { moveSpaceCursor(toX: x) }
            return true
        case .end:
            if spaceCursorPad === padView { endSpaceCursor() }
            return true
        }
    }

    private func beginSpaceCursor(x: Double, pad: DuplexPadView?) {
        commit()
        lastConversion = nil
        followUps = []
        showCandidates()
        spaceCursor = SpaceCursorTracker(startX: x)
        spaceCursorPad = pad
        if vibration && hasFullAccess {
            feedback.impactOccurred(intensity: 0.65)
        }
        setCursorDimming(true)
    }

    private func moveSpaceCursor(toX x: Double) {
        guard var tracker = spaceCursor else { return }
        let steps = tracker.move(toX: x)
        spaceCursor = tracker
        guard steps != 0 else { return }
        if !reading.isEmpty { commit() }
        lastConversion = nil
        if !followUps.isEmpty {
            followUps = []
            showCandidates()
        }
        textDocumentProxy.adjustTextPosition(byCharacterOffset: steps)
    }

    private func endSpaceCursor() {
        guard spaceCursor != nil else { return }
        spaceCursor = nil
        spaceCursorPad = nil
        bottomRow.setSpaceCursor(false)
        setCursorDimming(false)
    }

    private func setCursorDimming(_ dimmed: Bool) {
        for pad in [left, right, bottomRow.leftWa, bottomRow.rightWa, bottomRow.rightMark] {
            pad.setCursorDimming(dimmed, spaceActive: pad === spaceCursorPad)
        }
        let shared = dimmed && spaceCursorPad == nil
        bottomRow.setSpaceCursor(shared)
        bottomRow.leftMark.alpha = dimmed ? 0.45 : 1
        for key in [deleteKey, returnKey, backward, forward, settingsButton, globe] {
            key.alpha = dimmed ? 0.45 : 1
        }
    }

    private func cancelSharedSpaceCursor() {
        guard isViewLoaded else { return }
        bottomRow.space.cancelTracking(with: nil)
        if sharedSpaceHold.state != .possible && sharedSpaceHold.state != .failed {
            sharedSpaceHold.isEnabled = false
            sharedSpaceHold.isEnabled = true
        }
        endSpaceCursor()
        suppressSharedSpaceTap = false
    }

    private func enqueueControl(_ token: String) {
        let stroke = DuplexStroke(token: token)
        stream.begin(stroke)
        drain(stroke, cancel: false)
    }

    private func updateToolbar() {
        let composing = !reading.isEmpty
        returnKey.setTitle(composing ? "確定" : "改行", for: .normal)
        returnKey.accessibilityLabel = returnKey.currentTitle
        bottomRow.setComposing(composing)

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
        if UIDevice.current.userInterfaceIdiom == .pad { return 310 }
        return traitCollection.verticalSizeClass == .compact ? 208 : 278
    }

    private func showLayouts() {
        // A menu cannot be opened programmatically, so show the same choices in the candidate strip.
        strip.arrangedSubviews.forEach { $0.removeFromSuperview() }
        bar.contentOffset = .zero
        for (index, title) in [(0, "標準"), (1, "両手"), (4, "同時"), (2, "右手"), (3, "左手")] {
            var config = UIButton.Configuration.plain()
            config.title = title
            config.baseForegroundColor = layout == index ? .systemBlue : .label
            strip.addArrangedSubview(UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                self?.selectLayout(index)
            }))
        }
        strip.addArrangedSubview(UIButton(configuration: {
            var config = UIButton.Configuration.plain()
            config.title = "閉じる"
            return config
        }(), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            if self.reading.isEmpty { self.showCandidates() } else { self.convertOrRefresh() }
        }))
    }

    private func settingsElements() -> [UIMenuElement] {
        let layouts = [(0, "標準"), (1, "両手"), (4, "同時"), (2, "右手"), (3, "左手")].map { index, title in
            UIAction(title: title, state: layout == index ? .on : .off) { [weak self] _ in
                self?.selectLayout(index)
            }
        }
        var items: [UIMenuElement] = [UIMenu(title: "配列", options: .displayInline, children: layouts)]
        let modes = [("☆123", 0), ("ABC", 1), ("あいう", 2), ("絵文字", 3)].map { title, mode in
            UIAction(title: title, state: !split && right.mode == mode ? .on : .off) { [weak self] _ in
                guard let self else { return }
                if self.split { self.selectLayout(0) }
                self.commit()
                for pad in [self.left, self.right] { pad.uppercase = false; pad.mode = mode }
            }
        }
        items.append(UIMenu(title: "文字種", options: .displayInline, children: modes))
        items.append(UIAction(title: "読みへ戻す", image: UIImage(systemName: "arrow.uturn.backward"),
                              attributes: reading.isEmpty && lastConversion == nil ? .disabled : []) { [weak self] _ in
            self?.restoreReading()
        })
        items.append(UIAction(title: "打鍵音", image: UIImage(systemName: "speaker.wave.2"),
                              state: clicks ? .on : .off) { [weak self] _ in
            guard let self else { return }
            self.clicks.toggle()
            UserDefaults.standard.set(self.clicks, forKey: "clicks")
            self.tick()
        })
        items.append(UIAction(title: hasFullAccess ? "振動" : "振動（フルアクセスが必要）",
                              image: UIImage(systemName: "iphone.radiowaves.left.and.right"),
                              attributes: hasFullAccess ? [] : .disabled,
                              state: vibration && hasFullAccess ? .on : .off) { [weak self] _ in
            guard let self else { return }
            self.vibration.toggle()
            UserDefaults.standard.set(self.vibration, forKey: "vibration")
            self.tick()
        })
        return items
    }

    func selectLayout(_ index: Int) {
        cancelSharedSpaceCursor()
        left.cancelAllTouches()
        right.cancelAllTouches()
        bottomRow.leftWa.cancelAllTouches()
        bottomRow.rightWa.cancelAllTouches()
        bottomRow.rightMark.cancelAllTouches()
        layout = index
        if index == 1 || index == 4 {
            for pad in [left, right] { pad.mode = 2; pad.uppercase = false }
        }
        UserDefaults.standard.set(index, forKey: "layout")
        view.setNeedsLayout()
        if reading.isEmpty { showCandidates() } else { convertOrRefresh() }
    }

    private func convertOrRefresh() {
        if selection == nil && !reading.isEmpty { convert() } else { showCandidates() }
    }

    // The extension host can request layout repeatedly while the keyboard opens.
    // Only write frames when one of the inputs changes.
    private struct Geometry: Equatable {
        var frame: CGRect
        var layout: Int
        var globe: Bool
    }
    private var showsGlobe = true
    private var lastGeometry: Geometry?
    private static let gearFill = UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.23, alpha: 1) : UIColor(white: 0.74, alpha: 1) }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if height?.constant != preferredHeight { height?.constant = preferredHeight }
        let frame = view.bounds.inset(by: view.safeAreaInsets)
        let w = frame.width
        guard w >= 120, frame.height >= 100 else { lastGeometry = nil; return }
        let geometry = Geometry(frame: frame, layout: layout, globe: showsGlobe)
        guard geometry != lastGeometry else { return }
        lastGeometry = geometry
        globe.isHidden = !geometry.globe
        let top: CGFloat = frame.height < 220 ? 4 : 7
        let h: CGFloat = (frame.height < 220 ? 36 : 51.5) + top
        // The globe sits at the left of the candidate strip only where iOS requires it.
        let globeWidth: CGFloat = globe.isHidden ? 0 : 44
        globe.frame = CGRect(x: frame.minX + 4, y: frame.minY + top, width: globeWidth, height: h - top)
        let barLeft = frame.minX + 5 + globeWidth
        let barRight = frame.maxX - 5
        bar.frame = CGRect(x: barLeft, y: frame.minY + top,
                           width: max(0, barRight - barLeft), height: h - top)
        for pad in [left, right] {
            pad.kanaOnly = split
            pad.hidesBottomRow = split
        }
        bottomRow.isHidden = !split
        bottomRow.leftWa.isHidden = !split
        bottomRow.rightWa.isHidden = !split
        bottomRow.rightMark.isHidden = !split
        right.vowelPad = layout == 4
        let inset = w * 14 / 1206
        let area = CGRect(x: frame.minX + inset, y: frame.minY + h, width: w - 2 * inset,
                          height: max(0, frame.height - h - 3.5))
        left.isHidden = layout == 0 || layout == 2
        right.isHidden = layout == 3
        for key in [deleteKey, returnKey, backward, forward] { key.isHidden = !split }
        if split {
            // One eight-column grid. The two three-column pads meet at the
            // same seam as the middle of the double-width space key.
            let unit = area.width / 8
            let row = area.height / 4
            let inset = SplitKeySpacing.inset(width: unit, height: row)
            func cell(_ column: Int, _ start: CGFloat, _ span: CGFloat) -> CGRect {
                CGRect(x: area.minX + CGFloat(column) * unit, y: area.minY + start * row,
                       width: unit, height: span * row).insetBy(dx: inset, dy: inset)
            }
            backward.frame = cell(0, 0, 1.5)
            forward.frame = cell(0, 1.5, 1.5)
            settingsButton.frame = cell(0, 3, 1)
            settingsButton.backgroundColor = Self.gearFill
            deleteKey.frame = cell(7, 0, 2)
            returnKey.frame = cell(7, 2, 2)
            left.frame = CGRect(x: area.minX + unit, y: area.minY, width: 3 * unit, height: 3 * row)
            right.frame = CGRect(x: area.midX, y: area.minY, width: 3 * unit, height: 3 * row)
            bottomRow.frame = CGRect(x: left.frame.minX, y: left.frame.maxY, width: 6 * unit, height: row)
            for (pad, column) in [(bottomRow.leftWa, 2), (bottomRow.rightWa, 5), (bottomRow.rightMark, 6)] {
                pad.frame = CGRect(x: area.minX + CGFloat(column) * unit, y: left.frame.maxY, width: unit, height: row)
            }
        } else {
            let width = min(340, area.width * 0.84)
            left.frame = CGRect(origin: area.origin, size: CGSize(width: width, height: area.height))
            right.frame = layout == 0 ? area : CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
            let visiblePad = layout == 3 ? left : right
            settingsButton.frame = visiblePad.convert(visiblePad.settingsKeyFrame, to: view)
            settingsButton.backgroundColor = .clear
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        cancelSharedSpaceCursor()
        left.cancelAllTouches()
        right.cancelAllTouches()
        bottomRow.leftWa.cancelAllTouches()
        bottomRow.rightWa.cancelAllTouches()
        bottomRow.rightMark.cancelAllTouches()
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
        if KeyboardEditing.cursorOffsetAfterConversion(output) < 0, saved.suffix.isEmpty {
            editingProxy = true
            textDocumentProxy.adjustTextPosition(byCharacterOffset: -1)
            editingProxy = false
        }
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
        let isLeft = padView === left || padView === bottomRow.leftWa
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
        if token == "cursorLeft" || token == "cursorRight" {
            let wasComposing = !reading.isEmpty
            commit()
            lastConversion = nil
            updateToolbar()
            if token == "cursorRight", !repeatingControl,
               KeyboardEditing.cursorRightInsertsSpace(composing: wasComposing,
                                                       contextAfterInput: textDocumentProxy.documentContextAfterInput) {
                textDocumentProxy.insertText(" ")
            } else {
                textDocumentProxy.adjustTextPosition(byCharacterOffset: token == "cursorLeft" ? -1 : 1)
            }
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
