# DuplexKey

iPhone・iPadを両手で持ち、左右の親指で交互にかなを打つためのキーボードアプリと実験用Labです。先に触れた指を後から離しても、触れた順に入力を確定します。

## iOSアプリとカスタムキーボード拡張

`DuplexKey.xcodeproj`（Shared Scheme: `DuplexKey`）にネイティブSwift / UIKit実装を含みます。

- **対応OS / デバイス**: iOS 18.0以降、iPhone / iPad対応
- **Bundle ID**:
  - 本体アプリ: `com.kurogedelic.DuplexKey`
  - キーボード拡張: `com.kurogedelic.DuplexKey.keyboard`
- **ローカル動作**: 入力・変換はフルアクセス不要です。振動用に任意のフルアクセスを許可できます。許可するとOSの通信制限も解除されますが、通信や入力履歴の永続保存はありません。
- **構成**:
  - `Sources/DuplexKeyCore/`: フリック判定・濁音/半濁音/小文字サイクル・接触順確定ストリーム・`UITextDocumentProxy`向け差分適用ロジック
  - `Sources/DuplexKeyApp/`: キーボード有効化ガイドと試し打ち欄を備えたホストアプリ
  - `Sources/DuplexKeyKeyboard/`: 標準・両手・右手・左手切替とかな漢字変換を備えたCustom Keyboard Extension
  - `Tests/DuplexKeyTests/`: 入力エンジンのXCTestユニットテスト

### キーボードの有効化

1. 「設定」＞「一般」＞「キーボード」＞「キーボード」＞「新しいキーボードを追加…」から「DuplexKey」を追加します（フルアクセス不要）。
2. 入力時に地球儀キー（🌐）から「DuplexKey」に切り替えます。

### かな入力と変換

iPhoneは標準の5列4段、iPadは両手表示で起動します。右下の配列ボタン、または左列の「あいう」の長押しで配列を変更できます。左列で数字・英字・かな・絵文字に切り替えます。

「きょう」と入力し、上段の候補を横にスクロールして「今日」をタップしてください。「変換」で候補を順送りし、「確定」で選択中の文字列を確定できます。候補選択中の削除で元の読みに戻ります。読みが一致した候補を本文にライブ表示します。「？」や「、」は未確定のまま保持します。ひらがなに戻すには元の読みをタップしてください。配列選択欄で音と振動を切り替えられます。音はシステム設定、振動は端末とフルアクセスの許可に依存します。

拡張は [AzooKeyKanaKanjiConverter 0.7.0](https://github.com/azooKey/AzooKeyKanaKanjiConverter/tree/v0.7.0) の同梱辞書を使用します。初回ビルド時はSwiftPMによる取得が必要です。実行時はオフラインで動作し、学習は無効です。[ライセンス](ThirdPartyNotices.txt)

配列・打鍵音・振動の選択は拡張内に保存します。入力履歴は保存しません。iOSの「設定 → 一般 → キーボード → ユーザ辞書」で登録した項目のうち、補助辞書APIから得られる読みと単語を候補に加えます。ユーザ辞書の項目はタップで選択できます。

「よんじゅーご」→「45」、「あるでゅいーの」→「Arduino」、「りょうて」→「両手」に対応。数値は0〜9999の基本読みを対象にし、1桁は候補だけに表示します。

### 両手モードとジェスチャー

両手モードでは左右に3列4段のかなキーだけを表示し、下部の削除・変換・確定を共有します。英字・数字・絵文字には右下の配列ボタンで標準表示に戻して切り替えます。

- 下の操作バーを左右にスワイプすると未確定時は候補を移動、確定後はカーソルを移動します。
- 上にスワイプして確定、下にスワイプまたは戻る矢印で元の読みに戻します。直前の確定を戻せるのは同じ入力欄で前後の内容が確認できる場合だけです。
- 同じ入力セッションで明示的に選んだ候補を最大64組までメモリに保持し、同じ読みや先頭2文字以上が一致したときに優先表示します。キーボードが閉じると破棄します。

辞書の候補を確定すると、次に追加できる語を最大6件提示します。候補を押すまで本文は変わりません。

## CI / TestFlight

- **CI** (`.github/workflows/ci.yml`): PRおよび`main`へのpush時にGitHub-hosted macOS 26 Runner（Xcode 26）で署名不要のiOS Simulatorビルドとユニットテスト、LabのJSテストを実行します（配布用Secretsは参照しません）。
- **TestFlight配信** (`.github/workflows/testflight.yml`): `main`ブランチ限定・`workflow_dispatch`手動実行、`environment: testflight`。一時キーチェーン＋Apple Distribution手動署名（Profile名: `DuplexKey_AppStore` / `DuplexKey_Keyboard_AppStore`）、`github.run_number`によるビルド番号自動更新、Archive / IPA Export、App Store Connect APIキーでのアップロードと終了時クリーンアップを行います。

## Lab 01 を試す（Swift Playgrounds参照実装）

[ソースをZIPで取得](https://github.com/kurogedelic/DuplexKey/archive/refs/heads/main.zip)して展開し、iPadのSwift PlaygroundsまたはMacのXcodeで `DuplexKey.swiftpm` を開いて実行できます。PCでは `DuplexKey.swiftpm/Lab/index.html` をブラウザで直接開けます。両手操作にはマルチタッチ画面が必要です。

1. 左で「か」を押して左に滑らせ、そのまま指を止めます。
2. 右で「゛」をタップします。緑の「ぎ」が見えたら左を離してください。
3. 「ぎ」が確定します。先に離れた右手の操作は左手の直後に適用されます。

左右とも、タップ・左・上・右・下の順にあいうえお段。「゛」は直前のかなの濁音・半濁音・小文字を切り替えます。「わ」の上は「ん」、右は「ー」。

## 比較方法

「きょうはいいてんきですね」を片手と両手で各5回。毎回リセットし、順番は交互にします。正しく打ち終えた時点の秒数、削除数、指の移動量を比べます。重なりは反対の指が触れている間に始めた完了操作の数。移動量は接触中の軌跡のみをCSSピクセルで集計します。時間は最初の接触から最後の操作までの概算です。

## Test

- ネイティブエンジンのテスト: XcodeまたはCIで `DuplexKey` スキームのユニットテスト（`DuplexKeyTests`）を実行します。
- Lab（JS）のテスト: Node.js 18以上でリポジトリ直下から `node test.cjs` を実行します。

## License

[GPL-3.0-only](LICENSE)
