import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GifConversionError: LocalizedError {
    case sourceNotFound
    case ffmpegFailed(String)
    case nativeEncodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound:
            return "未找到源视频文件。"
        case .ffmpegFailed(let message):
            return "GIF 转换失败：\(message)"
        case .nativeEncodingFailed(let message):
            return "原生 GIF 编码失败：\(message)"
        }
    }
}

public enum GifConverter {
    /// Default GIF output URL placed alongside the source MP4.
    public static func defaultDestinationURL(for sourceURL: URL) -> URL {
        sourceURL.deletingPathExtension().appendingPathExtension("gif")
    }

    /// Locates an available `ffmpeg` binary in standard Homebrew/system paths or `PATH`.
    public static func findFFmpegExecutable() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let full = String(dir) + "/ffmpeg"
                if FileManager.default.isExecutableFile(atPath: full) {
                    return URL(fileURLWithPath: full)
                }
            }
        }
        return nil
    }

    /// Converts an MP4 recording to a high-quality palette-optimized GIF.
    /// Uses two-pass `ffmpeg` (`palettegen` + `paletteuse` with Sierra2_4a dithering) when available,
    /// with a zero-dependency native `AVAssetReader` + `ImageIO` fallback.
    public static func convertMP4ToGIF(
        sourceURL: URL,
        destinationURL: URL? = nil,
        fps: Int = 15,
        maxWidth: Int = 1280,
        preferFFmpeg: Bool = true
    ) async throws -> URL {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw GifConversionError.sourceNotFound
        }

        let dest = destinationURL ?? defaultDestinationURL(for: sourceURL)
        let targetFPS = max(5, min(fps, 30))
        let targetMaxWidth = max(160, maxWidth)

        if preferFFmpeg, let ffmpegURL = findFFmpegExecutable() {
            do {
                try await convertWithFFmpeg(
                    ffmpegURL: ffmpegURL,
                    sourceURL: sourceURL,
                    destinationURL: dest,
                    fps: targetFPS,
                    maxWidth: targetMaxWidth
                )
                return dest
            } catch {
                // Fall back to native ImageIO GIF encoding if ffmpeg fails unexpectedly.
                try await convertNatively(
                    sourceURL: sourceURL,
                    destinationURL: dest,
                    fps: targetFPS,
                    maxWidth: targetMaxWidth
                )
                return dest
            }
        }

        try await convertNatively(
            sourceURL: sourceURL,
            destinationURL: dest,
            fps: targetFPS,
            maxWidth: targetMaxWidth
        )
        return dest
    }

    private static func convertWithFFmpeg(
        ffmpegURL: URL,
        sourceURL: URL,
        destinationURL: URL,
        fps: Int,
        maxWidth: Int
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = ffmpegURL

                // High-quality 2-pass palette generation inside a single filtergraph (diff stats optimize screencast clarity).
                let filter = "fps=\(fps),scale='min(\(maxWidth),iw)':-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=256:stats_mode=diff[p];[s1][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle"
                process.arguments = [
                    "-nostdin",
                    "-y",
                    "-hide_banner",
                    "-loglevel", "error",
                    "-i", sourceURL.path,
                    "-vf", filter,
                    "-loop", "0",
                    destinationURL.path
                ]

                let stderrPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardError = stderrPipe
                process.standardOutput = FileHandle.nullDevice

                do {
                    try process.run()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if process.terminationStatus == 0,
                       FileManager.default.fileExists(atPath: destinationURL.path),
                       ((try? FileManager.default.attributesOfItem(atPath: destinationURL.path)[.size] as? NSNumber)?.int64Value ?? 0) > 0 {
                        continuation.resume()
                    } else {
                        let errMsg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(process.terminationStatus)"
                        try? FileManager.default.removeItem(at: destinationURL)
                        continuation.resume(throwing: GifConversionError.ffmpegFailed(errMsg))
                    }
                } catch {
                    try? FileManager.default.removeItem(at: destinationURL)
                    continuation.resume(throwing: GifConversionError.ffmpegFailed(error.localizedDescription))
                }
            }
        }
    }

    private static func convertNatively(
        sourceURL: URL,
        destinationURL: URL,
        fps: Int,
        maxWidth: Int
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let durationTime = try await asset.load(.duration)
        let durationSeconds = max(0.05, CMTimeGetSeconds(durationTime))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else {
            throw GifConversionError.nativeEncodingFailed("视频不包含有效画面轨道。")
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let transformed = naturalSize.applying(preferredTransform)
        let srcW = max(1, abs(transformed.width))
        let srcH = max(1, abs(transformed.height))
        let scale = srcW > CGFloat(maxWidth) ? (CGFloat(maxWidth) / srcW) : 1.0
        let dstSize = CGSize(width: round(srcW * scale), height: round(srcH * scale))

        let frameInterval = 1.0 / Double(fps)
        let totalFrames = max(1, min(Int(ceil(durationSeconds * Double(fps))), 900))

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = dstSize
                generator.requestedTimeToleranceBefore = CMTime(seconds: frameInterval * 0.45, preferredTimescale: 600)
                generator.requestedTimeToleranceAfter = CMTime(seconds: frameInterval * 0.45, preferredTimescale: 600)

                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try? FileManager.default.removeItem(at: destinationURL)
                }

                guard let destination = CGImageDestinationCreateWithURL(
                    destinationURL as CFURL,
                    UTType.gif.identifier as CFString,
                    totalFrames,
                    nil
                ) else {
                    continuation.resume(throwing: GifConversionError.nativeEncodingFailed("无法创建 GIF 输出目标。"))
                    return
                }

                let fileProps: [CFString: Any] = [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFLoopCount: 0
                    ]
                ]
                CGImageDestinationSetProperties(destination, fileProps as CFDictionary)

                let frameProps: [CFString: Any] = [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFUnclampedDelayTime: frameInterval,
                        kCGImagePropertyGIFDelayTime: frameInterval
                    ]
                ]

                var writtenFrames = 0
                for idx in 0..<totalFrames {
                    let t = min(Double(idx) * frameInterval, max(0, durationSeconds - 0.01))
                    let cmTime = CMTime(seconds: t, preferredTimescale: 600)
                    if let cgImage = try? generator.copyCGImage(at: cmTime, actualTime: nil) {
                        CGImageDestinationAddImage(destination, cgImage, frameProps as CFDictionary)
                        writtenFrames += 1
                    }
                }

                guard writtenFrames > 0, CGImageDestinationFinalize(destination) else {
                    try? FileManager.default.removeItem(at: destinationURL)
                    continuation.resume(throwing: GifConversionError.nativeEncodingFailed("GIF 封装失败。"))
                    return
                }

                continuation.resume()
            }
        }
    }
}
