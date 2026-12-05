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

        function ensureViewport() {
            var meta = document.querySelector('meta[name="viewport"]');
            if (!meta) {
                meta = document.createElement('meta');
                meta.name = 'viewport';
                document.head && document.head.appendChild(meta);
            }
            if (meta && !meta.content.includes('width=device-width')) {
                meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=5.0, viewport-fit=cover';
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

        function reportDetectedVideo(absUrl) {
            if (!absUrl) return;
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.videoDetected) {
                window.webkit.messageHandlers.videoDetected.postMessage(absUrl);
            }
        }

        function requestVideoDownload(rawUrl, suggestedName) {
            var absUrl = resolveURL(rawUrl);
            if (!absUrl) return;
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.downloadVideo) {
                window.webkit.messageHandlers.downloadVideo.postMessage({
                    url: absUrl,
                    filename: suggestedName || ''
                });
            }
        }

        function isolateButtonEvents(btn, onTap) {
            var stopOnly = function(e) {
                e.stopPropagation();
                if (typeof e.stopImmediatePropagation === 'function') {
                    e.stopImmediatePropagation();
                }
            };
            btn.addEventListener('touchstart', stopOnly, true);
            btn.addEventListener('pointerdown', stopOnly, true);
            btn.addEventListener('mousedown', stopOnly, true);
            btn.addEventListener('touchend', stopOnly, true);
            btn.addEventListener('pointerup', stopOnly, true);
            btn.addEventListener('click', function(e) {
                e.preventDefault();
                stopOnly(e);
                onTap();
            }, true);
        }

        function createDownloadButton(getUrlFn, filename, floating) {
            var btn = document.createElement('button');
            btn.type = 'button';
            btn.className = 'd-video-dl-btn';
            btn.textContent = '⬇ Descargar';
            btn.setAttribute('aria-label', 'Descargar video');
            btn.style.cssText = floating
                ? 'position:absolute;top:10px;right:10px;z-index:9999;background:rgba(24,119,242,0.92);color:#fff;border:1px solid rgba(255,255,255,0.28);border-radius:16px;padding:6px 12px;font-size:12px;font-weight:700;line-height:1.2;cursor:pointer;backdrop-filter:blur(6px);-webkit-backdrop-filter:blur(6px);box-shadow:0 2px 8px rgba(0,0,0,0.35);'
                : 'display:inline-flex;align-items:center;gap:4px;margin:6px 0;padding:6px 12px;background:#1877f2;color:#fff;border:none;border-radius:14px;font-size:12px;font-weight:700;line-height:1.2;cursor:pointer;';

            isolateButtonEvents(btn, function() {
                var url = getUrlFn();
                if (url) {
                    requestVideoDownload(url, filename);
                }
            });
            return btn;
        }

        function attachToVideo(video) {
            var src = getVideoSource(video);
            if (!src) return;
            reportDetectedVideo(src);

            var parent = video.parentElement;
            if (!parent || parent === document.body) {
                return;
            }

            if (video.dataset.dDlBound === '1') {
                return;
            }
            video.dataset.dDlBound = '1';

            var parentStyle = getComputedStyle(parent);
            if (parentStyle.position === 'static') {
                parent.style.position = 'relative';
            }
            if (!parent.querySelector('.d-video-dl-btn')) {
                var suggested = (document.title || 'd_video').replace(/[^a-zA-Z0-9_-]+/g, '_').slice(0, 40);
                parent.appendChild(createDownloadButton(function() {
                    return getVideoSource(video);
                }, suggested, true));
            }
        }

        function enhanceVideosAndLinks() {
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
                attachToVideo(videos[i]);
            }

            var links = document.querySelectorAll('a[href]');
            for (var j = 0; j < links.length; j++) {
                var link = links[j];
                if (link.dataset.dDlLinkBound === '1') continue;
                var href = link.getAttribute('href') || '';
                if (!VIDEO_REGEX.test(href)) continue;

                link.dataset.dDlLinkBound = '1';
                var suggested = link.getAttribute('download') || link.getAttribute('title') || '';
                var wrap = document.createElement('div');
                wrap.style.cssText = 'display:block;margin:4px 0;';
                wrap.appendChild(createDownloadButton(function(capturedHref) {
                    return function() { return capturedHref; };
                }(href), suggested, false));
                if (link.parentElement && !link.parentElement.querySelector('.d-video-dl-btn')) {
                    link.insertAdjacentElement('afterend', wrap);
                }
            }
        }

        window.__dEnhance = function() {
            ensureViewport();
            reportTheme();
            enhanceVideosAndLinks();
        };

        window.__dEnhance();
        window.addEventListener('load', window.__dEnhance);

        document.addEventListener('loadedmetadata', function(e) {
            if (e.target && e.target.tagName === 'VIDEO') {
                attachToVideo(e.target);
            }
        }, true);

        document.addEventListener('play', function(e) {
            if (e.target && e.target.tagName === 'VIDEO') {
                attachToVideo(e.target);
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
                nc.addObserver(forName: .dWebViewGoBack, object: nil, queue: .main) { [weak webView] _ in
                    if webView?.canGoBack == true {
                        webView?.goBack()
                    }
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
               let urlString = message.body as? String,
               let url = URL(string: urlString) {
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
