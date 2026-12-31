// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import WebKit

@main
struct DuplexKey: App {
    var body: some Scene {
        WindowGroup { LabView() }
    }
}

struct LabView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        if let url = Bundle.module.url(forResource: "index", withExtension: "html", subdirectory: "Lab") {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            view.loadHTMLString("Lab/index.html が見つかりません", baseURL: nil)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
