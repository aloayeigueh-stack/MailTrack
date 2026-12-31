import SwiftUI
import UIKit
import WebKit

/// Shows the HTML part of a mail in a WKWebView.
/// JavaScript from the mail is off, the base URL is nil (so the mail cannot
/// read local files), and links open in Safari, Mail or Phone.
struct HTMLView: UIViewRepresentable {
    let html: String
    let inlineParts: [MailInlinePart]
    let allowRemoteImages: Bool
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.allowsBackForwardNavigationGestures = false
        let doc = MIME.renderHTMLDocument(html, inlineParts: inlineParts, allowRemoteImages: allowRemoteImages)
        context.coordinator.lastDocument = doc
        webView.loadHTMLString(doc, baseURL: nil)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        let doc = MIME.renderHTMLDocument(html, inlineParts: inlineParts, allowRemoteImages: allowRemoteImages)
        if doc != context.coordinator.lastDocument {
            context.coordinator.lastDocument = doc
            webView.loadHTMLString(doc, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: HTMLView
        var lastDocument: String = ""

        init(_ parent: HTMLView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if navigationAction.navigationType == .linkActivated {
                let scheme = url.scheme?.lowercased() ?? ""
                if scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel" {
                    UIApplication.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }
            // The first load of the document: about:blank with a nil base URL.
            if url.scheme == "about" || navigationAction.navigationType == .other {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            measure(webView)
        }

        /// Asks the page how tall the content is, so the web view has no
        /// scroll of its own and the message screen scrolls as one page.
        private func measure(_ webView: WKWebView) {
            let js = "Math.max(document.body ? document.body.scrollHeight : 0, document.documentElement ? document.documentElement.scrollHeight : 0)"
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                guard let self = self else { return }
                var value: CGFloat = 0
                if let n = result as? NSNumber { value = CGFloat(truncating: n) }
                else if let d = result as? Double { value = CGFloat(d) }
                guard value > 0 else { return }
                DispatchQueue.main.async {
                    let clamped = min(max(value + 2, 40), 20000)
                    if abs(self.parent.height - clamped) > 1 {
                        self.parent.height = clamped
                    }
                }
            }
        }
    }
}
