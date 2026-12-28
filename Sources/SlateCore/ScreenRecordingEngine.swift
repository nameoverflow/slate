import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
import ScreenCaptureKit
import VideoToolbox

public struct RecordingStreamGeometry: Equatable {
    /// Display-local capture rect in points, top-left origin (matches SCStreamConfiguration.sourceRect).
    public let sourceRect: CGRect
    /// Even pixel width for H.264 YUV 4:2:0 encoding.
    public let pixelWidth: Int
    /// Even pixel height for H.264 YUV 4:2:0 encoding.
    public let pixelHeight: Int

    public init(sourceRect: CGRect, pixelWidth: Int, pixelHeight: Int) {
        self.sourceRect = sourceRect
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public enum RecordingGeometry {
    /// Converts an AppKit view-local selection rect (bottom-left origin, in points) into a
    /// ScreenCaptureKit top-left `sourceRect` and even pixel dimensions aligned 1:1 with the backing scale.
    public static func computeStreamGeometry(
        selectionRect: CGRect,
        screenSize: CGSize,
        scale: CGFloat
    ) -> RecordingStreamGeometry {
        let effectiveScale = max(scale, 1.0)
        let screenBounds = CGRect(origin: .zero, size: screenSize)
        let clamped = selectionRect.standardized.intersection(screenBounds)
        let safeRect = clamped.isNull ? CGRect(x: 0, y: 0, width: min(64, screenSize.width), height: min(64, screenSize.height)) : clamped

        let maxEvenPixelW = max(2, (Int(floor(screenSize.width * effectiveScale)) / 2) * 2)
        let maxEvenPixelH = max(2, (Int(floor(screenSize.height * effectiveScale)) / 2) * 2)

        let rawPixelW = Int(round(safeRect.width * effectiveScale))
        let rawPixelH = Int(round(safeRect.height * effectiveScale))

        // Floor to even >= 2, clamped to display bounds, so VideoToolbox H.264 never sees odd dimensions.
        let pixelW = min(maxEvenPixelW, max(2, (rawPixelW / 2) * 2))
        let pixelH = min(maxEvenPixelH, max(2, (rawPixelH / 2) * 2))

        // Keep sourceRect matched 1:1 to exact pixelW/pixelH to prevent chroma/stride drift or resampling blur.
        let alignedW = CGFloat(pixelW) / effectiveScale
        let alignedH = CGFloat(pixelH) / effectiveScale

        let topLeftY = screenSize.height - safeRect.maxY
        let alignedX = max(0, min(safeRect.minX, screenSize.width - alignedW))
        let alignedY = max(0, min(topLeftY, screenSize.height - alignedH))

        // Snap origin to pixel grid for crisp text rendering.
        let snappedX = min(floor(alignedX * effectiveScale) / effectiveScale, screenSize.width - alignedW)
        let snappedY = min(floor(alignedY * effectiveScale) / effectiveScale, screenSize.height - alignedH)

        return RecordingStreamGeometry(
            sourceRect: CGRect(
                x: max(0, snappedX),
                y: max(0, snappedY),
                width: alignedW,
                height: alignedH
            ),
            pixelWidth: pixelW,
            pixelHeight: pixelH
        )
    }

    /// Computes a crisp, balanced H.264 bitrate (bps) scaled by pixel area and target FPS.
    public static func recommendedBitrate(pixelWidth: Int, pixelHeight: Int, fps: Int = 60) -> Int {
        let pixels = Double(max(2, pixelWidth)) * Double(max(2, pixelHeight))
        let effectiveFPS = Double(max(15, fps))
        // ~0.14 bits/pixel-frame scales well for screen content:
        // 600x400@60 -> ~2.0 Mbps, 1920x1080@60 -> ~17.4 Mbps (capped cleanly), 3024x1964@60 -> 24 Mbps.
        let raw = pixels * effectiveFPS * 0.14
        let clamped = max(2_000_000.0, min(raw, 24_000_000.0))
        return Int(round(clamped / 100_000.0) * 100_000.0)
    }

    public static func defaultOutputDirectory() -> URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies", isDirectory: true)
        return movies.appendingPathComponent("Slate", isDirectory: true)
    }

    public static func defaultVideoFilename(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "Slate_\(formatter.string(from: date)).mp4"
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(floor(seconds)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func formatFileSize(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 {
            return String(format: "%.0f KB", kb)
        }
        let mb = kb / 1024.0
        if mb < 1024.0 {
            return String(format: "%.1f MB", mb)
        }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

public struct RecordingResult {
    public let fileURL: URL
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let fileSize: Int64
    public let thumbnail: CGImage?

    public init(
        fileURL: URL,
        duration: TimeInterval,
        pixelWidth: Int,
        pixelHeight: Int,
        fileSize: Int64,
        thumbnail: CGImage?
    ) {
        self.fileURL = fileURL
        self.duration = duration
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSize = fileSize
        self.thumbnail = thumbnail
    }
}

public enum ScreenRecordingError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case alreadyRecording
    case notRecording
    case noFramesCaptured
    case writerFailed(String)
    case streamFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得屏幕录制权限，请在「系统设置 → 隐私与安全性 → 屏幕录制」中允许 Slate。"
        case .displayNotFound:
            return "未找到对应的显示器。"
        case .alreadyRecording:
            return "当前已在录屏中。"
        case .notRecording:
            return "当前没有进行中的录屏。"
        case .noFramesCaptured:
            return "录屏时间过短，未捕获到有效画面。"
        case .writerFailed(let msg):
            return "视频编码失败：\(msg)"
        case .streamFailed(let msg):
            return "录屏流异常中断：\(msg)"
        }
    }
}

/// Hardware-accelerated 60fps H.264 MP4 screen recorder powered by ScreenCaptureKit + AVAssetWriter.
public final class ScreenRecordingEngine: NSObject {
    public var onUnexpectedStop: ((Error) -> Void)?

    private let videoQueue = DispatchQueue(label: "com.slate.recording.video", qos: .userInitiated)
    private let stateLock = NSLock()

    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?

    private var outputURL: URL?
    private var geometry: RecordingStreamGeometry?
    private var isRecordingActive = false
    private var isStopping = false

    // Accessed exclusively on `videoQueue`
    private var hasStartedSession = false
    private var firstFramePTS: CMTime = .invalid
    private var lastAppendedPTS: CMTime = .invalid
    private var firstFrameHostTime: CFTimeInterval = 0
    private var framesAppended: Int = 0
    private var lastWriteError: Error?

    public var isRecording: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isRecordingActive
    }

    public override init() {
        super.init()
    }

    public func startRecording(
        displayID: CGDirectDisplayID,
        screenSize: CGSize,
        scale: CGFloat,
        selectionRect: CGRect,
        outputURL: URL,
        excludedWindowIDs: Set<CGWindowID> = [],
        fps: Int = 60
    ) async throws {
        guard ScreenCaptureService.hasScreenRecordingPermission() else {
            ScreenCaptureService.requestScreenRecordingPermission()
            throw ScreenRecordingError.permissionDenied
        }

        let alreadyActive: Bool = stateLock.withLock {
            if isRecordingActive { return true }
            isRecordingActive = true
            isStopping = false
            return false
        }
        guard !alreadyActive else {
            throw ScreenRecordingError.alreadyRecording
        }

        do {
            let geom = RecordingGeometry.computeStreamGeometry(
                selectionRect: selectionRect,
                screenSize: screenSize,
                scale: scale
            )

            let directory = outputURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: outputURL.path) {
                try FileManager.default.removeItem(at: outputURL)
            }

            let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
                throw ScreenRecordingError.displayNotFound
            }

            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownApps = shareable.applications.filter { $0.processID == ownPID }
            let excludedSCWindows = shareable.windows.filter {
                $0.owningApplication?.processID == ownPID || excludedWindowIDs.contains($0.windowID)
            }

            let filter: SCContentFilter
            if !ownApps.isEmpty {
                // Excludes all windows belonging to Slate (including the dashed border overlay),
                // with zero excepted windows so the recorded video stays 100% clean.
                filter = SCContentFilter(
                    display: scDisplay,
                    excludingApplications: ownApps,
                    exceptingWindows: []
                )
            } else {
                filter = SCContentFilter(display: scDisplay, excludingWindows: excludedSCWindows)
            }

            let streamConfig = SCStreamConfiguration()
            streamConfig.sourceRect = geom.sourceRect
            streamConfig.width = geom.pixelWidth
            streamConfig.height = geom.pixelHeight
            streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(15, fps)))
            streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
            streamConfig.colorSpaceName = CGColorSpace.sRGB
            streamConfig.showsCursor = true
            streamConfig.capturesAudio = false
            streamConfig.queueDepth = 5
            streamConfig.scalesToFit = false

            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true

            let bitrate = RecordingGeometry.recommendedBitrate(
                pixelWidth: geom.pixelWidth,
                pixelHeight: geom.pixelHeight,
                fps: fps
            )
            let compressionProps: [String: Any] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false
            ]
            let colorProps: [String: Any] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: geom.pixelWidth,
                AVVideoHeightKey: geom.pixelHeight,
                AVVideoCompressionPropertiesKey: compressionProps,
                AVVideoColorPropertiesKey: colorProps
            ]

            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = true

            let adaptorAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: geom.pixelWidth,
                kCVPixelBufferHeightKey as String: geom.pixelHeight
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: adaptorAttrs
            )

            guard writer.canAdd(input) else {
                throw ScreenRecordingError.writerFailed("无法添加 H.264 视频轨。")
            }
            writer.add(input)

            let scStream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)

            videoQueue.sync {
                self.assetWriter = writer
                self.videoInput = input
                self.pixelBufferAdaptor = adaptor
                self.outputURL = outputURL
                self.geometry = geom
                self.hasStartedSession = false
                self.firstFramePTS = .invalid
                self.lastAppendedPTS = .invalid
                self.firstFrameHostTime = 0
                self.framesAppended = 0
                self.lastWriteError = nil
            }
            self.stream = scStream

            try await scStream.startCapture()
        } catch {
            cleanupAfterFailure(removingFileAt: outputURL)
            throw error
        }
    }

    public func stopRecording() async throws -> RecordingResult {
        let canStop: Bool = stateLock.withLock {
            guard isRecordingActive, !isStopping else { return false }
            isStopping = true
            return true
        }
        guard canStop else {
            throw ScreenRecordingError.notRecording
        }

        let activeStream = self.stream
        self.stream = nil

        if let activeStream = activeStream {
            do {
                try await activeStream.stopCapture()
            } catch {
                // Stream may already have stopped; continue to finalize any buffered frames.
            }
        }

        let finishInfo: (
            writer: AVAssetWriter?,
            input: AVAssetWriterInput?,
            url: URL?,
            geometry: RecordingStreamGeometry?,
            started: Bool,
            frames: Int,
            duration: TimeInterval,
            writeError: Error?
        ) = videoQueue.sync {
            let now = CACurrentMediaTime()
            let elapsed: TimeInterval
            if self.hasStartedSession {
                let wallElapsed = max(0.05, now - self.firstFrameHostTime)
                let ptsElapsed = self.lastAppendedPTS.isValid ? CMTimeGetSeconds(self.lastAppendedPTS) : 0
                elapsed = max(wallElapsed, ptsElapsed + (1.0 / 60.0))
                let endTime = CMTime(seconds: elapsed, preferredTimescale: 600)
                self.videoInput?.markAsFinished()
                if self.assetWriter?.status == .writing {
                    self.assetWriter?.endSession(atSourceTime: endTime)
                }
            } else {
                elapsed = 0
            }

            let info = (
                writer: self.assetWriter,
                input: self.videoInput,
                url: self.outputURL,
                geometry: self.geometry,
                started: self.hasStartedSession,
                frames: self.framesAppended,
                duration: elapsed,
                writeError: self.lastWriteError
            )

            self.assetWriter = nil
            self.videoInput = nil
            self.pixelBufferAdaptor = nil
            self.outputURL = nil
            self.geometry = nil
            self.hasStartedSession = false
            self.firstFramePTS = .invalid
            self.lastAppendedPTS = .invalid
            self.framesAppended = 0
            self.lastWriteError = nil
            return info
        }

        stateLock.withLock {
            isRecordingActive = false
            isStopping = false
        }

        guard let url = finishInfo.url, let geom = finishInfo.geometry else {
            throw ScreenRecordingError.notRecording
        }

        guard finishInfo.started, finishInfo.frames > 0, let writer = finishInfo.writer else {
            finishInfo.writer?.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            if let writeErr = finishInfo.writeError {
                throw ScreenRecordingError.writerFailed(writeErr.localizedDescription)
            }
            throw ScreenRecordingError.noFramesCaptured
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }

        if writer.status != .completed {
            let msg = writer.error?.localizedDescription ?? finishInfo.writeError?.localizedDescription ?? "未知编码错误"
            try? FileManager.default.removeItem(at: url)
            throw ScreenRecordingError.writerFailed(msg)
        }

        let attrs = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 else {
            try? FileManager.default.removeItem(at: url)
            throw ScreenRecordingError.writerFailed("生成的视频文件为空。")
        }

        let asset = AVURLAsset(url: url)
        let actualDuration: TimeInterval
        if let loaded = try? await asset.load(.duration), loaded.isNumeric, CMTimeGetSeconds(loaded) > 0 {
            actualDuration = CMTimeGetSeconds(loaded)
        } else {
            actualDuration = finishInfo.duration
        }

        let thumbnail = Self.generateThumbnail(for: asset)

        return RecordingResult(
            fileURL: url,
            duration: actualDuration,
            pixelWidth: geom.pixelWidth,
            pixelHeight: geom.pixelHeight,
            fileSize: fileSize,
            thumbnail: thumbnail
        )
    }

    public func cancelRecording() async {
        let shouldCancel: Bool = stateLock.withLock {
            guard isRecordingActive else { return false }
            isStopping = true
            return true
        }
        guard shouldCancel else { return }

        let activeStream = self.stream
        self.stream = nil
        if let activeStream = activeStream {
            try? await activeStream.stopCapture()
        }

        let (writer, url): (AVAssetWriter?, URL?) = videoQueue.sync {
            let w = self.assetWriter
            let u = self.outputURL
            self.assetWriter = nil
            self.videoInput = nil
            self.pixelBufferAdaptor = nil
            self.outputURL = nil
            self.geometry = nil
            self.hasStartedSession = false
            self.firstFramePTS = .invalid
            self.lastAppendedPTS = .invalid
            self.framesAppended = 0
            self.lastWriteError = nil
            return (w, u)
        }

        writer?.cancelWriting()
        if let url = url {
            try? FileManager.default.removeItem(at: url)
        }

        stateLock.withLock {
            isRecordingActive = false
            isStopping = false
        }
    }

    private func cleanupAfterFailure(removingFileAt url: URL) {
        self.stream = nil
        videoQueue.sync {
            self.assetWriter?.cancelWriting()
            self.assetWriter = nil
            self.videoInput = nil
            self.pixelBufferAdaptor = nil
            self.outputURL = nil
            self.geometry = nil
            self.hasStartedSession = false
            self.firstFramePTS = .invalid
            self.lastAppendedPTS = .invalid
            self.framesAppended = 0
            self.lastWriteError = nil
        }
        try? FileManager.default.removeItem(at: url)
        stateLock.withLock {
            isRecordingActive = false
            isStopping = false
        }
    }

    private static func generateThumbnail(for asset: AVAsset) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 240)
        return try? generator.copyCGImage(at: .zero, actualTime: nil)
    }
}

extension ScreenRecordingEngine: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard CMSampleBufferIsValid(sampleBuffer) else { return }

        let stopping: Bool = stateLock.withLock { !isRecordingActive || isStopping }
        if stopping { return }

        // Only encode complete screen frames (skip .idle, .blank, .suspended, etc.).
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard let writer = assetWriter, let input = videoInput, let adaptor = pixelBufferAdaptor else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, pts.isNumeric else { return }

        if !hasStartedSession {
            guard writer.startWriting() else {
                lastWriteError = writer.error
                return
            }
            writer.startSession(atSourceTime: .zero)
            firstFramePTS = pts
            firstFrameHostTime = CACurrentMediaTime()
            hasStartedSession = true
        }

        guard writer.status == .writing else {
            if let err = writer.error {
                lastWriteError = err
            }
            return
        }

        let relativePTS = CMTimeSubtract(pts, firstFramePTS)
        guard relativePTS.isValid, relativePTS.isNumeric, CMTimeCompare(relativePTS, .zero) >= 0 else { return }

        if lastAppendedPTS.isValid && CMTimeCompare(relativePTS, lastAppendedPTS) <= 0 {
            return
        }

        guard input.isReadyForMoreMediaData else { return }
        if adaptor.append(pixelBuffer, withPresentationTime: relativePTS) {
            lastAppendedPTS = relativePTS
            framesAppended += 1
        } else if let err = writer.error {
            lastWriteError = err
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        let shouldNotify: Bool = stateLock.withLock {
            isRecordingActive && !isStopping
        }
        if shouldNotify {
            DispatchQueue.main.async { [weak self] in
                self?.onUnexpectedStop?(ScreenRecordingError.streamFailed(error.localizedDescription))
            }
        }
    }
}
