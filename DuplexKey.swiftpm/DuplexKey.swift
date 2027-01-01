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
        if let url = labIndexURL() {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            view.loadHTMLString("Lab/index.html が見つかりません", baseURL: nil)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

private func labIndexURL() -> URL? {
    for bundle in [Bundle.main, Bundle(for: LabBundleToken.self)] {
        if let url = bundle.url(forResource: "index", withExtension: "html", subdirectory: "Lab") {
            return url
        }
    }
    return nil
}

private final class LabBundleToken {}
