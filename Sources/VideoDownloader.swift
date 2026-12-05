#if canImport(FFmpeg_Kit)
import FFmpeg_Kit
#endif
#if canImport(ffmpegkit)
import ffmpegkit
#endif
import Foundation
import Photos
import SwiftUI
import UIKit
import WebKit

final class VideoDownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    struct StatusBanner: Equatable {
        let message: String
        let isError: Bool
        let savedFileURL: URL?
    }

    @Published var isDownloading = false
    @Published var isConverting = false
    @Published var progress: Double = 0
    @Published var activeFileName: String?
    @Published var statusBanner: StatusBanner?

    private var urlSession: URLSession?
    private let filenamesLock = NSLock()
    private var pendingFilenames: [Int: String] = [:]
    private let ffmpegQueue = DispatchQueue(label: "com.custom.wrapper.distintas.ffmpeg", qos: .userInitiated)
    private var activeURL: URL?
    private var dismissWorkItem: DispatchWorkItem?

    private static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        self.urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func download(url: URL, suggestedFilename: String? = nil, cookieStore: WKHTTPCookieStore? = nil) {
        DispatchQueue.main.async {
            if self.isDownloading && self.activeURL == url {
                return
            }

            let resolvedName = Self.sanitizeFilename(
                suggestedFilename,
                fallbackURL: url
            )

            self.dismissWorkItem?.cancel()
            self.activeURL = url
            self.isDownloading = true
            self.isConverting = false
            self.progress = 0
            self.activeFileName = resolvedName
            self.statusBanner = nil

            if url.pathExtension.lowercased() == "m3u8" {
                self.downloadHLSStream(url: url, baseName: (resolvedName as NSString).deletingPathExtension)
                return
            }

            let startTask: ([HTTPCookie]) -> Void = { [weak self] cookies in
                guard let self, let session = self.urlSession else { return }
                var request = URLRequest(url: url)
                request.setValue("https://distintas.net/", forHTTPHeaderField: "Referer")
                request.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
                if !cookies.isEmpty {
                    let headers = HTTPCookie.requestHeaderFields(with: cookies)
                    for (key, value) in headers {
                        request.setValue(value, forHTTPHeaderField: key)
                    }
                }
                let task = session.downloadTask(with: request)
                self.setPendingFilename(resolvedName, for: task.taskIdentifier)
                task.resume()
            }

            if let cookieStore {
                cookieStore.getAllCookies { cookies in
                    startTask(cookies)
                }
            } else {
                startTask([])
            }
        }
    }

    private func downloadHLSStream(url: URL, baseName: String) {
        let cleanBase = baseName.isEmpty ? "d_video" : baseName
        let mp4Name = cleanBase + ".mp4"
        let tempMP4URL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + "_" + mp4Name)

        DispatchQueue.main.async {
            self.isDownloading = true
            self.isConverting = true
            self.progress = 0
            self.activeFileName = mp4Name
        }

        ffmpegQueue.async { [weak self] in
            guard let self else { return }
            let headerArg = "Referer: https://distintas.net/\r\nUser-Agent: \(Self.mobileUserAgent)\r\n"
            let remuxArgs = [
                "-y",
                "-headers", headerArg,
                "-i", url.absoluteString,
                "-c", "copy",
                "-bsf:a", "aac_adtstoasc",
                "-movflags", "+faststart",
                tempMP4URL.path
            ]

            let remuxSession = FFmpegKit.execute(withArguments: remuxArgs)
            var ok = ReturnCode.isSuccess(remuxSession?.getReturnCode())
                && FileManager.default.fileExists(atPath: tempMP4URL.path)

            if !ok {
                try? FileManager.default.removeItem(at: tempMP4URL)
                let transcodeArgs = [
                    "-y",
                    "-headers", headerArg,
                    "-i", url.absoluteString,
                    "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2",
                    "-c:v", "h264_videotoolbox",
                    "-allow_sw", "1",
                    "-b:v", "5000k",
                    "-pix_fmt", "yuv420p",
                    "-c:a", "aac",
                    "-b:a", "192k",
                    "-ac", "2",
                    "-movflags", "+faststart",
                    tempMP4URL.path
                ]
                let transcodeSession = FFmpegKit.execute(withArguments: transcodeArgs)
                ok = ReturnCode.isSuccess(transcodeSession?.getReturnCode())
                    && FileManager.default.fileExists(atPath: tempMP4URL.path)
            }

            if ok {
                self.persistAndSaveToPhotosIfPossible(sourceURL: tempMP4URL, filename: mp4Name)
            } else {
                try? FileManager.default.removeItem(at: tempMP4URL)
                self.showBanner(message: "No se pudo descargar el stream HLS", isError: true, savedFileURL: nil)
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        DispatchQueue.main.async {
            self.progress = ratio
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let httpResponse = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            _ = popPendingFilename(for: downloadTask.taskIdentifier)
            showBanner(message: "Error HTTP \(httpResponse.statusCode) al descargar", isError: true, savedFileURL: nil)
            return
        }

        let mimeType = (downloadTask.response?.mimeType ?? "").lowercased()
        var filename = popPendingFilename(for: downloadTask.taskIdentifier)
            ?? Self.sanitizeFilename(downloadTask.response?.suggestedFilename, fallbackURL: downloadTask.originalRequest?.url)

        if (filename as NSString).pathExtension.isEmpty || (filename as NSString).pathExtension.lowercased() == "bin" {
            let inferredExt = Self.extensionFromMimeType(mimeType)
            if !inferredExt.isEmpty {
                let stem = (filename as NSString).deletingPathExtension
                filename = (stem.isEmpty ? "d_video" : stem) + "." + inferredExt
            }
        }

        if mimeType.contains("mpegurl"), let url = downloadTask.originalRequest?.url {
            downloadHLSStream(url: url, baseName: (filename as NSString).deletingPathExtension)
            return
        }

        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + "_" + filename)
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
            handleDownloadedFile(at: tempCopy, preferredFilename: filename)
        } catch {
            showBanner(message: "Error al preparar archivo: \(error.localizedDescription)", isError: true, savedFileURL: nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        _ = popPendingFilename(for: task.taskIdentifier)
        if let error {
            showBanner(message: "Error de descarga: \(error.localizedDescription)", isError: true, savedFileURL: nil)
        }
    }

    func handleDownloadedFile(at tempURL: URL, preferredFilename: String) {
        let safeName = Self.sanitizeFilename(preferredFilename, fallbackURL: tempURL)
        let ext = (safeName as NSString).pathExtension.lowercased()

        if ext == "webm" {
            convertWebMAndSave(tempWebMURL: tempURL, originalFilename: safeName)
            return
        }

        persistAndSaveToPhotosIfPossible(sourceURL: tempURL, filename: safeName)
    }

    private func convertWebMAndSave(tempWebMURL: URL, originalFilename: String) {
        let mp4Name = ((originalFilename as NSString).deletingPathExtension) + ".mp4"
        let tempMP4URL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + "_" + mp4Name)

        DispatchQueue.main.async {
            self.isDownloading = true
            self.isConverting = true
            self.activeFileName = mp4Name
        }

        ffmpegQueue.async { [weak self] in
            guard let self else { return }
            let args = [
                "-y",
                "-i", tempWebMURL.path,
                "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2",
                "-c:v", "h264_videotoolbox",
                "-allow_sw", "1",
                "-b:v", "5000k",
                "-pix_fmt", "yuv420p",
                "-c:a", "aac",
                "-b:a", "192k",
                "-ac", "2",
                "-movflags", "+faststart",
                tempMP4URL.path
            ]

            let session = FFmpegKit.execute(withArguments: args)
            let success = ReturnCode.isSuccess(session?.getReturnCode())
                && FileManager.default.fileExists(atPath: tempMP4URL.path)

            if success {
                try? FileManager.default.removeItem(at: tempWebMURL)
                self.persistAndSaveToPhotosIfPossible(sourceURL: tempMP4URL, filename: mp4Name)
            } else {
                try? FileManager.default.removeItem(at: tempMP4URL)
                self.persistAndSaveToPhotosIfPossible(
                    sourceURL: tempWebMURL,
                    filename: originalFilename,
                    conversionFailed: true
                )
            }
        }
    }

    private func persistAndSaveToPhotosIfPossible(
        sourceURL: URL,
        filename: String,
        conversionFailed: Bool = false
    ) {
        let savedURL: URL
        do {
            savedURL = try saveToAppDocuments(from: sourceURL, filename: filename)
        } catch {
            showBanner(message: "No se pudo guardar el video: \(error.localizedDescription)", isError: true, savedFileURL: nil)
            return
        }

        if UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(savedURL.path) {
            saveVideoToPhotosLibrary(fileURL: savedURL, displayName: filename)
        } else {
            let prefix = conversionFailed
                ? "No se pudo convertir; guardado en Archivos: "
                : "Guardado en Archivos > Distintas: "
            showBanner(
                message: prefix + filename,
                isError: conversionFailed,
                savedFileURL: savedURL
            )
        }
    }

    func dismissBanner() {
        DispatchQueue.main.async {
            self.dismissWorkItem?.cancel()
            self.statusBanner = nil
        }
    }

    func presentShareSheet(for fileURL: URL) {
        DispatchQueue.main.async {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
            let keyWindow = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)
            guard var topController = keyWindow?.rootViewController else {
                return
            }
            while let presented = topController.presentedViewController {
                topController = presented
            }
            guard topController.view.window != nil,
                  !topController.isBeingPresented,
                  !topController.isBeingDismissed,
                  !(topController is UIActivityViewController) else {
                return
            }

            let activityVC = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
            if let popover = activityVC.popoverPresentationController {
                popover.sourceView = topController.view
                popover.sourceRect = CGRect(
                    x: topController.view.bounds.midX,
                    y: topController.view.bounds.maxY - 60,
                    width: 0,
                    height: 0
                )
                popover.permittedArrowDirections = []
            }
            topController.present(activityVC, animated: true)
        }
    }

    private func saveVideoToPhotosLibrary(fileURL: URL, displayName: String) {
        let performSave = {
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: fileURL, options: nil)
            }) { [weak self] success, error in
                if success {
                    self?.showBanner(
                        message: "Guardado en Carrete y Archivos: \(displayName)",
                        isError: false,
                        savedFileURL: fileURL
                    )
                } else {
                    self?.showBanner(
                        message: "Guardado en Archivos (\(error?.localizedDescription ?? "Fotos no disponible"))",
                        isError: false,
                        savedFileURL: fileURL
                    )
                }
            }
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            switch status {
            case .authorized, .limited:
                performSave()
            default:
                self?.showBanner(
                    message: "Permiso de Fotos denegado; guardado en Archivos: \(displayName)",
                    isError: true,
                    savedFileURL: fileURL
                )
            }
        }
    }

    private func saveToAppDocuments(from sourceURL: URL, filename: String) throws -> URL {
        let fm = FileManager.default
        let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let baseName = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension

        var candidate = docsDir.appendingPathComponent(filename)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let suffix = ext.isEmpty ? "\(baseName)_\(index)" : "\(baseName)_\(index).\(ext)"
            candidate = docsDir.appendingPathComponent(suffix)
            index += 1
        }

        if sourceURL.standardizedFileURL == candidate.standardizedFileURL {
            return candidate
        }
        try fm.moveItem(at: sourceURL, to: candidate)
        return candidate
    }

    private func showBanner(message: String, isError: Bool, savedFileURL: URL?) {
        DispatchQueue.main.async {
            self.activeURL = nil
            self.isDownloading = false
            self.isConverting = false
            self.progress = 0
            self.activeFileName = nil
            self.statusBanner = StatusBanner(
                message: message,
                isError: isError,
                savedFileURL: savedFileURL
            )

            self.dismissWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.statusBanner = nil
            }
            self.dismissWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 7.0, execute: item)
        }
    }

    private func setPendingFilename(_ name: String, for taskId: Int) {
        filenamesLock.lock()
        pendingFilenames[taskId] = name
        filenamesLock.unlock()
    }

    private func popPendingFilename(for taskId: Int) -> String? {
        filenamesLock.lock()
        defer { filenamesLock.unlock() }
        return pendingFilenames.removeValue(forKey: taskId)
    }

    private static func extensionFromMimeType(_ mime: String) -> String {
        if mime.contains("mp4") { return "mp4" }
        if mime.contains("webm") { return "webm" }
        if mime.contains("quicktime") { return "mov" }
        if mime.contains("m4v") { return "m4v" }
        return ""
    }

    static func sanitizeFilename(_ raw: String?, fallbackURL: URL?) -> String {
        let fallbackRaw = fallbackURL?.lastPathComponent ?? ""
        let fallbackName = fallbackRaw.isEmpty || fallbackRaw == "/" ? "d_video.mp4" : fallbackRaw
        let urlExt = fallbackURL?.pathExtension ?? ""

        let trimmed = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\\", with: "_")

        var chosen = trimmed.isEmpty ? fallbackName : trimmed
        if (chosen as NSString).pathExtension.isEmpty, !urlExt.isEmpty {
            chosen += ".\(urlExt)"
        }
        return chosen
    }
}
