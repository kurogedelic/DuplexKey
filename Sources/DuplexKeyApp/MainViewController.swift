// SPDX-License-Identifier: GPL-3.0-only
import UIKit

final class MainViewController: UIViewController {
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let textView = UITextView()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "DuplexKey"
        view.backgroundColor = .systemGroupedBackground

        setupScrollView()
        setupSections()
    }

    private func setupScrollView() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = 16
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16)
        ])

        let preferredWidth = contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32)
        preferredWidth.priority = .defaultHigh
        preferredWidth.isActive = true
    }

    private func setupSections() {
        contentStack.addArrangedSubview(makeIntroCard())
        contentStack.addArrangedSubview(makeTryCard())
        contentStack.addArrangedSubview(makeSetupCard())
        contentStack.addArrangedSubview(makeReferenceCard())
    }

    private func makeCard() -> UIStackView {
        let card = UIStackView()
        card.axis = .vertical
        card.spacing = 10
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 12
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
        return card
    }

    private func makeHeading(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        label.numberOfLines = 0
        return label
    }

    private func makeBody(_ text: String, secondary: Bool = false) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = secondary ? .secondaryLabel : .label
        label.numberOfLines = 0
        return label
    }

    private func makeIntroCard() -> UIView {
        let card = makeCard()
        card.addArrangedSubview(makeHeading("両手親指かなフリックキーボード"))
        card.addArrangedSubview(makeBody(
            "左右の親指で交互にかなを打つためのキーボードです。先に触れた指を後から離しても、触れた順に入力が確定します。右下の配列ボタンから「両手」を選べます。入力・変換にフルアクセスは不要です。振動を使う場合のみ、設定でフルアクセスを許可してください。許可するとOS上は通信も可能になりますが、DuplexKeyは通信や入力履歴の保存を行いません。"
        ))
        return card
    }

    private func makeTryCard() -> UIView {
        let card = makeCard()
        card.addArrangedSubview(makeHeading("入力を試す"))
        card.addArrangedSubview(makeBody("例文: きょうはいいてんきですね", secondary: true))

        textView.font = .preferredFont(forTextStyle: .title3)
        textView.backgroundColor = .tertiarySystemGroupedBackground
        textView.layer.cornerRadius = 8
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.heightAnchor.constraint(equalToConstant: 140).isActive = true
        card.addArrangedSubview(textView)

        let buttonRow = UIStackView()
        buttonRow.axis = .horizontal
        buttonRow.spacing = 12
        buttonRow.distribution = .fillEqually

        var clearConfig = UIButton.Configuration.tinted()
        clearConfig.title = "クリア"
        let clearButton = UIButton(configuration: clearConfig)
        clearButton.addTarget(self, action: #selector(clearText), for: .touchUpInside)

        var dismissConfig = UIButton.Configuration.tinted()
        dismissConfig.title = "キーボードを閉じる"
        let dismissButton = UIButton(configuration: dismissConfig)
        dismissButton.addTarget(self, action: #selector(dismissKeyboard), for: .touchUpInside)

        buttonRow.addArrangedSubview(clearButton)
        buttonRow.addArrangedSubview(dismissButton)
        card.addArrangedSubview(buttonRow)

        return card
    }

    private func makeSetupCard() -> UIView {
        let card = makeCard()
        card.addArrangedSubview(makeHeading("キーボードの有効化"))
        card.addArrangedSubview(makeBody(
            """
            1. 「設定」アプリを開く
            2. 「一般」＞「キーボード」＞「キーボード」＞「新しいキーボードを追加…」
            3. 「DuplexKey」を選択して追加
            4. 入力欄をタップし、地球儀キー（🌐）から「DuplexKey」に切り替え
            """
        ))

        var openConfig = UIButton.Configuration.filled()
        openConfig.title = "設定を開く"
        let openButton = UIButton(configuration: openConfig)
        openButton.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        card.addArrangedSubview(openButton)

        return card
    }

    private func makeReferenceCard() -> UIView {
        let card = makeCard()
        card.addArrangedSubview(makeHeading("操作のめやす"))
        card.addArrangedSubview(makeBody(
            """
            • 左右ともタップ・左・上・右・下の順にあ・い・う・え・お段
            • 「゛」は直前のかなの濁音・半濁音・小文字を切り替え
            • 「わ」の上は「ん」、右は「ー」、下は「〜」
            • 例: 左で「か」を左に滑らせたまま右で「゛」をタップし、左を離すと「ぎ」が確定
            """,
            secondary: true
        ))
        return card
    }

    @objc private func clearText() {
        textView.text = ""
    }

    @objc private func dismissKeyboard() {
        textView.resignFirstResponder()
    }

    @objc private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
