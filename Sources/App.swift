import SwiftUI

@main
struct DClientApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    private let homeURL = URL(string: "https://distintas.net/")!
    private static let videoExtensions: Set<String> = ["webm", "mp4", "mov", "m4v", "m3u8"]

    @StateObject private var downloadManager = VideoDownloadManager()
    @State private var backgroundColor = Color(red: 24.0 / 255.0, green: 25.0 / 255.0, blue: 26.0 / 255.0)
    @State private var isDarkTheme = true
    @State private var currentURL: URL?
    @State private var canGoBack = false
    @State private var canGoForward = false
    @State private var detectedVideoURL: URL?

    private var activeVideoURL: URL? {
        if let url = currentURL, Self.videoExtensions.contains(url.pathExtension.lowercased()) {
            return url
        }
        return detectedVideoURL
    }

    private var shouldShowFloatingControls: Bool {
        canGoBack || canGoForward || activeVideoURL != nil || (currentURL != nil && currentURL != homeURL)
    }

    var body: some View {
        ZStack {
            backgroundColor
                .ignoresSafeArea()

            WebView(
                url: homeURL,
                downloadManager: downloadManager,
                onThemeChange: { rgbColor, isDark in
                    backgroundColor = rgbColor
                    isDarkTheme = isDark
                },
                onNavigationStateChange: { url, canBack, canForward in
                    currentURL = url
                    canGoBack = canBack
                    canGoForward = canForward
                },
                onVideoDetected: { videoURL in
                    detectedVideoURL = videoURL
                }
            )
            .ignoresSafeArea(.container, edges: .bottom)

            VStack(spacing: 10) {
                if downloadManager.isDownloading {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.white)
                            Text(
                                downloadManager.isConverting
                                ? "Convirtiendo a MP4: \(downloadManager.activeFileName ?? "")"
                                : (downloadManager.activeFileName ?? "Descargando video...")
                            )
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if !downloadManager.isConverting {
                                Text("\(Int(downloadManager.progress * 100))%")
                                    .font(.caption2.monospacedDigit())
                                    .opacity(0.85)
                            }
                        }
                        if !downloadManager.isConverting {
                            ProgressView(value: downloadManager.progress)
                                .progressViewStyle(.linear)
                                .tint(Color(red: 24.0 / 255.0, green: 119.0 / 255.0, blue: 242.0 / 255.0))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .environment(\.colorScheme, .dark)
                    .shadow(radius: 6)
                } else if let banner = downloadManager.statusBanner {
                    HStack(spacing: 10) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(banner.isError ? .yellow : .green)
                        Text(banner.message)
                            .font(.caption.weight(.medium))
                            .lineLimit(2)
                        if let fileURL = banner.savedFileURL {
                            Button("Compartir") {
                                downloadManager.presentShareSheet(for: fileURL)
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.cyan)
                        }
                        Button {
                            downloadManager.dismissBanner()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .shadow(radius: 6)
                }

                Spacer()

                if shouldShowFloatingControls {
                    HStack(spacing: 14) {
                        Button {
                            NotificationCenter.default.post(name: .dWebViewGoBack, object: nil)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.body.weight(.semibold))
                                .frame(width: 28, height: 28)
                        }
                        .foregroundStyle(.white.opacity((canGoBack || activeVideoURL != nil) ? 1.0 : 0.45))
                        .accessibilityLabel("Atrás")

                        if canGoForward {
                            Button {
                                NotificationCenter.default.post(name: .dWebViewGoForward, object: nil)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.body.weight(.semibold))
                                    .frame(width: 28, height: 28)
                            }
                            .foregroundStyle(.white)
                            .accessibilityLabel("Adelante")
                        }

                        Button {
                            NotificationCenter.default.post(name: .dWebViewReload, object: nil)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 28, height: 28)
                        }
                        .foregroundStyle(.white.opacity(0.9))
                        .accessibilityLabel("Recargar")

                        if let videoURL = activeVideoURL {
                            Button {
                                NotificationCenter.default.post(name: .dWebViewDownloadURL, object: videoURL)
                            } label: {
                                Label("Descargar", systemImage: "arrow.down.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Color(red: 24.0 / 255.0, green: 119.0 / 255.0, blue: 242.0 / 255.0),
                                        in: Capsule()
                                    )
                            }
                            .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                    .padding(.bottom, 8)
                }
            }
            .padding(.top, 8)
            .padding(.horizontal, 16)
        }
        .preferredColorScheme(isDarkTheme ? .dark : .light)
    }
}

extension Notification.Name {
    static let dWebViewGoBack = Notification.Name("dWebViewGoBack")
    static let dWebViewGoForward = Notification.Name("dWebViewGoForward")
    static let dWebViewReload = Notification.Name("dWebViewReload")
    static let dWebViewDownloadURL = Notification.Name("dWebViewDownloadURL")
}
