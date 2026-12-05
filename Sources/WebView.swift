import SwiftUI
import UIKit
import WebKit

struct WebView: UIViewRepresentable {
    let url: URL
    @ObservedObject var downloadManager: VideoDownloadManager
    let onThemeChange: (Color, Bool) -> Void
    let onNavigationStateChange: (URL?, Bool, Bool) -> Void
    let onVideoDetected: (URL?) -> Void

    func makeUIView(context: Context) -> WKWebView {
        let userContentController = WKUserContentController()
        userContentController.add(
            WeakScriptMessageHandler(delegate: context.coordinator),
            name: "themeColor"
        )
        userContentController.add(
            WeakScriptMessageHandler(delegate: context.coordinator),
            name: "downloadVideo"
        )
        userContentController.add(
            WeakScriptMessageHandler(delegate: context.coordinator),
            name: "videoDetected"
        )
        userContentController.addUserScript(
            WKUserScript(
                source: Self.pageEnhancementScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )

        let config = WKWebViewConfiguration()
        config.userContentController = userContentController
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator

        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(
            context.coordinator,
            action: #selector(Coordinator.handleRefresh(_:)),
            for: .valueChanged
        )
        webView.scrollView.refreshControl = refreshControl
        context.coordinator.attach(to: webView)

        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(
            downloadManager: downloadManager,
            onThemeChange: onThemeChange,
            onNavigationStateChange: onNavigationStateChange,
            onVideoDetected: onVideoDetected
        )
    }

    private static let pageEnhancementScript = """
    (function() {
        var VIDEO_REGEX = /\\.(webm|mp4|mov|m4v|m3u8)(\\?.*|#.*)?$/i;
        var lastReportedVideo = null;

        function ensureViewport() {
            var meta = document.querySelector('meta[name="viewport"]');
            if (!meta) {
                meta = document.createElement('meta');
                meta.name = 'viewport';
                document.head && document.head.appendChild(meta);
            }
            if (meta && !meta.content.includes('width=device-width')) {
                meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=5.0';
            }
        }

        function reportTheme() {
            if (!document.body || !window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.themeColor) {
                return;
            }
            var bg = getComputedStyle(document.body).backgroundColor;
            if (!bg || bg === 'rgba(0, 0, 0, 0)' || bg === 'transparent') {
                bg = getComputedStyle(document.documentElement).backgroundColor;
            }
            window.webkit.messageHandlers.themeColor.postMessage(bg || 'rgb(24, 25, 26)');
        }

        function resolveURL(raw) {
            if (!raw || raw.indexOf('blob:') === 0 || raw.indexOf('data:') === 0) {
                return null;
            }
            try {
                return new URL(raw, window.location.href).href;
            } catch (e) {
                return null;
            }
        }

        function getVideoSource(video) {
            var candidates = [
                video.currentSrc,
                video.getAttribute('src'),
                video.dataset ? video.dataset.src : ''
            ];
            var sources = video.querySelectorAll('source');
            for (var i = 0; i < sources.length; i++) {
                candidates.push(sources[i].getAttribute('src'));
                if (sources[i].dataset && sources[i].dataset.src) {
                    candidates.push(sources[i].dataset.src);
                }
            }
            for (var j = 0; j < candidates.length; j++) {
                var resolved = resolveURL(candidates[j]);
                if (resolved) return resolved;
            }
            return null;
        }

        function pickBestVideoURL() {
            var videos = document.querySelectorAll('video');
            var playingSrc = null;
            var bestVisibleSrc = null;
            var bestArea = 0;

            for (var i = 0; i < videos.length; i++) {
                var v = videos[i];
                var src = getVideoSource(v);
                if (!src) continue;
                var rect = v.getBoundingClientRect();
                var visible = rect.width > 20 && rect.height > 20 && rect.bottom > 0 && rect.top < window.innerHeight;
                if (!v.paused && !v.ended) {
                    playingSrc = src;
                    break;
                }
                if (visible) {
                    var area = rect.width * rect.height;
                    if (area >= bestArea) {
                        bestArea = area;
                        bestVisibleSrc = src;
                    }
                } else if (!bestVisibleSrc) {
                    bestVisibleSrc = src;
                }
            }

            if (playingSrc || bestVisibleSrc) {
                return playingSrc || bestVisibleSrc;
            }

            var links = document.querySelectorAll('a[href]');
            for (var j = 0; j < links.length; j++) {
                var href = links[j].getAttribute('href') || '';
                if (VIDEO_REGEX.test(href)) {
                    var resolved = resolveURL(href);
                    if (resolved) return resolved;
                }
            }
            return null;
        }

        function scanAndReportVideo() {
            if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.videoDetected) {
                return;
            }
            var found = pickBestVideoURL() || '';
            if (found !== lastReportedVideo) {
                lastReportedVideo = found;
                window.webkit.messageHandlers.videoDetected.postMessage(found);
            }
        }

        window.__dCloseActiveOverlay = function() {
            if (document.fullscreenElement && document.exitFullscreen) {
                try { document.exitFullscreen(); return true; } catch (e) {}
            }
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
                if (videos[i].webkitDisplayingFullscreen && videos[i].webkitExitFullscreen) {
                    try { videos[i].webkitExitFullscreen(); return true; } catch (e) {}
                }
            }

            var selectors = [
                '[role="dialog"] [aria-label*="close" i]',
                '[role="dialog"] [aria-label*="cerrar" i]',
                '[role="dialog"] button.close',
                '[role="dialog"] .close',
                '.modal.show [data-dismiss="modal"]',
                '.modal.open .close',
                '.lightbox .close',
                'button[aria-label="Close"]',
                'button[aria-label="Cerrar"]'
            ];
            for (var s = 0; s < selectors.length; s++) {
                var el = document.querySelector(selectors[s]);
                if (el) {
                    var r = el.getBoundingClientRect();
                    if (r.width > 0 && r.height > 0) {
                        el.click();
                        return true;
                    }
                }
            }

            var activeVideo = document.querySelector('video');
            if (activeVideo) {
                var container = activeVideo.closest('[class*="modal" i], [class*="overlay" i], [class*="lightbox" i], [class*="viewer" i]');
                if (container) {
                    var closeBtn = container.querySelector('button[aria-label*="close" i], button[aria-label*="cerrar" i], [class*="close" i], [data-close]');
                    if (closeBtn) {
                        var cr = closeBtn.getBoundingClientRect();
                        if (cr.width > 0 && cr.height > 0) {
                            closeBtn.click();
                            return true;
                        }
                    }
                }
            }
            return false;
        };

        window.__dEnhance = function() {
            ensureViewport();
            reportTheme();
            scanAndReportVideo();
        };

        window.__dEnhance();
        window.addEventListener('load', window.__dEnhance);
        window.addEventListener('popstate', window.__dEnhance);
        window.addEventListener('hashchange', window.__dEnhance);

        document.addEventListener('loadedmetadata', function(e) {
            if (e.target && e.target.tagName === 'VIDEO') {
                scanAndReportVideo();
            }
        }, true);

        document.addEventListener('play', function(e) {
            if (e.target && e.target.tagName === 'VIDEO') {
                var src = getVideoSource(e.target);
                if (src && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.videoDetected) {
                    lastReportedVideo = src;
                    window.webkit.messageHandlers.videoDetected.postMessage(src);
                }
            }
        }, true);

        if (typeof MutationObserver !== 'undefined') {
            var pendingRun = false;
            var scheduleUpdate = function() {
                if (pendingRun) return;
                pendingRun = true;
                setTimeout(function() {
                    pendingRun = false;
                    window.__dEnhance();
                }, 250);
            };
            var observer = new MutationObserver(scheduleUpdate);
            if (document.documentElement) {
                observer.observe(document.documentElement, {
                    childList: true,
                    subtree: true
                });
            }
        }
    })();
    """

    final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
        weak var delegate: WKScriptMessageHandler?

        init(delegate: WKScriptMessageHandler) {
            self.delegate = delegate
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            delegate?.userContentController(userContentController, didReceive: message)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
        weak var webView: WKWebView?
        let downloadManager: VideoDownloadManager
        var onThemeChange: (Color, Bool) -> Void
        var onNavigationStateChange: (URL?, Bool, Bool) -> Void
        var onVideoDetected: (URL?) -> Void

        private var urlObservation: NSKeyValueObservation?
        private var canGoBackObservation: NSKeyValueObservation?
        private var canGoForwardObservation: NSKeyValueObservation?
        private var navObservers: [NSObjectProtocol] = []
        private var activeDownloads: [ObjectIdentifier: (tempURL: URL, filename: String)] = [:]

        init(
            downloadManager: VideoDownloadManager,
            onThemeChange: @escaping (Color, Bool) -> Void,
            onNavigationStateChange: @escaping (URL?, Bool, Bool) -> Void,
            onVideoDetected: @escaping (URL?) -> Void
        ) {
            self.downloadManager = downloadManager
            self.onThemeChange = onThemeChange
            self.onNavigationStateChange = onNavigationStateChange
            self.onVideoDetected = onVideoDetected
        }

        deinit {
            for observer in navObservers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func attach(to webView: WKWebView) {
            self.webView = webView
            urlObservation = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                self?.notifyNavigationState(view)
            }
            canGoBackObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                self?.notifyNavigationState(view)
            }
            canGoForwardObservation = webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                self?.notifyNavigationState(view)
            }

            for observer in navObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            navObservers.removeAll()

            let nc = NotificationCenter.default
            navObservers.append(
                nc.addObserver(forName: .dWebViewGoBack, object: nil, queue: .main) { [weak self] _ in
                    self?.handleBackAction()
                }
            )
            navObservers.append(
                nc.addObserver(forName: .dWebViewGoForward, object: nil, queue: .main) { [weak webView] _ in
                    if webView?.canGoForward == true {
                        webView?.goForward()
                    }
                }
            )
            navObservers.append(
                nc.addObserver(forName: .dWebViewReload, object: nil, queue: .main) { [weak webView] _ in
                    webView?.reload()
                }
            )
            navObservers.append(
                nc.addObserver(forName: .dWebViewDownloadURL, object: nil, queue: .main) { [weak self] note in
                    guard let self, let url = note.object as? URL else { return }
                    self.downloadManager.download(
                        url: url,
                        suggestedFilename: nil,
                        cookieStore: self.webView?.configuration.websiteDataStore.httpCookieStore
                    )
                }
            )
        }

        private func handleBackAction() {
            guard let webView else { return }
            let homeURL = URL(string: "https://distintas.net/")!
            webView.evaluateJavaScript("window.__dCloseActiveOverlay ? window.__dCloseActiveOverlay() : false;") { [weak webView] result, _ in
                let closedOverlay = (result as? Bool) == true
                if closedOverlay {
                    webView?.evaluateJavaScript("window.__dEnhance && window.__dEnhance();")
                    return
                }
                guard let webView else { return }
                if webView.canGoBack {
                    webView.goBack()
                } else {
                    webView.evaluateJavaScript("window.history.length > 1") { histRes, _ in
                        if (histRes as? Bool) == true {
                            webView.evaluateJavaScript("window.history.back();")
                        } else if webView.url != homeURL {
                            webView.load(URLRequest(url: homeURL))
                        }
                    }
                }
            }
        }

        private func notifyNavigationState(_ webView: WKWebView) {
            let currentURL = webView.url
            let canGoBack = webView.canGoBack
            let canGoForward = webView.canGoForward
            DispatchQueue.main.async {
                self.onNavigationStateChange(currentURL, canGoBack, canGoForward)
            }
        }

        @objc func handleRefresh(_ sender: UIRefreshControl) {
            webView?.reload()
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            if message.name == "themeColor", let rawColor = message.body as? String {
                guard let (color, isDark) = Self.parseCSSColor(rawColor) else {
                    return
                }
                DispatchQueue.main.async {
                    self.onThemeChange(color, isDark)
                }
                return
            }

            if message.name == "videoDetected",
               let urlString = message.body as? String {
                let url = urlString.isEmpty ? nil : URL(string: urlString)
                DispatchQueue.main.async {
                    self.onVideoDetected(url)
                }
                return
            }

            if message.name == "downloadVideo",
               let payload = message.body as? [String: Any],
               let urlString = payload["url"] as? String,
               let url = URL(string: urlString) {
                let filename = payload["filename"] as? String
                downloadManager.download(
                    url: url,
                    suggestedFilename: filename,
                    cookieStore: webView?.configuration.websiteDataStore.httpCookieStore
                )
            }
        }

        private static func parseCSSColor(_ css: String) -> (Color, Bool)? {
            let trimmed = css.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let openIdx = trimmed.firstIndex(of: "("),
                  let closeIdx = trimmed.lastIndex(of: ")"),
                  openIdx < closeIdx else {
                return nil
            }
            let inner = trimmed[trimmed.index(after: openIdx)..<closeIdx]
            let parts = inner
                .split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count >= 3 else {
                return nil
            }
            if parts.count >= 4, parts[3] <= 0.01 {
                return nil
            }

            let r = min(max(parts[0] / 255.0, 0), 1)
            let g = min(max(parts[1] / 255.0, 0), 1)
            let b = min(max(parts[2] / 255.0, 0), 1)
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            return (Color(red: r, green: g, blue: b), luminance < 0.5)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.onVideoDetected(nil)
            }
            notifyNavigationState(webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.scrollView.refreshControl?.endRefreshing()
            notifyNavigationState(webView)
            webView.evaluateJavaScript("window.__dEnhance && window.__dEnhance();")
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
            notifyNavigationState(webView)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
            notifyNavigationState(webView)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
                return
            }

            guard let targetURL = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            let scheme = targetURL.scheme?.lowercased() ?? ""
            if scheme != "http" && scheme != "https" && scheme != "about" && scheme != "blob" && scheme != "data" {
                UIApplication.shared.open(targetURL)
                decisionHandler(.cancel)
                return
            }

            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if !navigationResponse.canShowMIMEType {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            navigationAction: WKNavigationAction,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }

        func webView(
            _ webView: WKWebView,
            navigationResponse: WKNavigationResponse,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }

        func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String,
            completionHandler: @escaping (URL?) -> Void
        ) {
            let safeName = VideoDownloadManager.sanitizeFilename(suggestedFilename, fallbackURL: response.url)
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "_" + safeName)
            activeDownloads[ObjectIdentifier(download)] = (dest, safeName)
            completionHandler(dest)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let info = activeDownloads.removeValue(forKey: ObjectIdentifier(download)) else {
                return
            }
            downloadManager.handleDownloadedFile(at: info.tempURL, preferredFilename: info.filename)
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            activeDownloads.removeValue(forKey: ObjectIdentifier(download))
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
                completionHandler()
            })
            presentAlert(alert, onUnavailable: completionHandler)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in
                completionHandler(false)
            })
            alert.addAction(UIAlertAction(title: "Aceptar", style: .default) { _ in
                completionHandler(true)
            })
            presentAlert(alert) {
                completionHandler(false)
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { textField in
                textField.text = defaultText
            }
            alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in
                completionHandler(nil)
            })
            alert.addAction(UIAlertAction(title: "Aceptar", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            presentAlert(alert) {
                completionHandler(nil)
            }
        }

        private func presentAlert(_ alert: UIAlertController, onUnavailable: () -> Void) {
            let keyWindow = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)
            guard var topController = keyWindow?.rootViewController else {
                onUnavailable()
                return
            }
            while let presented = topController.presentedViewController {
                topController = presented
            }
            guard !topController.isBeingDismissed else {
                onUnavailable()
                return
            }
            topController.present(alert, animated: true)
        }
    }
}
