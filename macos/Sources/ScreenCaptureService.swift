import AppKit
import CoreGraphics
import Foundation
#if canImport(ScreenCaptureKit)
import ScreenCaptureKit
#endif

struct CapturedFrame {
    let imagePath: String?
    let diffPercent: Double
    let width: Int
    let height: Int
    let didChange: Bool
}

/// Event-driven ScreenCaptureKit capture with downscaling (max 1280px wide) and lightweight
/// grayscale tile-grid frame diffing so unchanged frames are gated before encoding/sending.
final class ScreenCaptureService {
    let maxWidthPx: Int
    let changeThresholdPct: Double
    private let outputDirectory: URL
    private let gridWidth = 32
    private let gridHeight = 18
    private var previousSignature: [UInt8]?
    private var previousImagePath: String?

    init(
        maxWidthPx: Int = 1280,
        changeThresholdPct: Double = 2.0,
        outputDirectory: URL? = nil
    ) {
        self.maxWidthPx = max(1, maxWidthPx)
        self.changeThresholdPct = min(100.0, max(0.0, changeThresholdPct))
        // Must match the brain's allowed image root (/tmp/antidive); see ensurePrivateDirectory.
        self.outputDirectory = outputDirectory
            ?? URL(fileURLWithPath: "/tmp/antidive", isDirectory: true)
    }

    func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    func resetDiffBaseline() {
        previousSignature = nil
        previousImagePath = nil
    }

    /// Capture the active display as a downscaled JPEG and compute diff % vs. the previous frame.
    /// Paints opaque black boxes over any `redactRects` (e.g. `AXSecureTextField` bounds in global
    /// top-left logical coordinates) BEFORE computing diff or encoding JPEG.
    /// Skips JPEG encoding/disk write when `!force` and diff is below `changeThresholdPct`.
    /// Returns nil when permission is missing or ScreenCaptureKit is unavailable.
    func captureLatestFrame(force: Bool = false, redactRects: [CGRect] = []) async -> CapturedFrame? {
        guard hasScreenRecordingPermission() else { return nil }
        #if canImport(ScreenCaptureKit)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = selectTargetDisplay(from: content.displays) else { return nil }

            let targetWidth = min(display.width, maxWidthPx)
            let scaleRatio = Double(targetWidth) / Double(max(display.width, 1))
            let targetHeight = max(1, Int((Double(display.height) * scaleRatio).rounded()))

            // Exclude AntiDive's own windows (e.g. teaching overlay) so highlights never pollute diffs.
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownBundleID = Bundle.main.bundleIdentifier
            let excludedWindows = content.windows.filter { window in
                guard let app = window.owningApplication else { return false }
                if app.processID == ownPID { return true }
                if let ownBundleID, app.bundleIdentifier == ownBundleID { return true }
                return false
            }

            let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
            let config = SCStreamConfiguration()
            config.width = targetWidth
            config.height = targetHeight
            config.showsCursor = false

            let rawImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let image = redactRects.isEmpty
                ? rawImage
                : maskSensitiveRects(
                    in: rawImage,
                    rects: redactRects,
                    displayRect: CGRect(x: Double(display.frame.origin.x), y: Double(display.frame.origin.y), width: Double(display.width), height: Double(display.height))
                )
            let signature = downsampleGrayscaleSignature(image)
            let hasBaseline = previousSignature != nil
            let diffPct = computeDiffPercent(previous: previousSignature, current: signature)
            let didChange = force || !hasBaseline || diffPct >= changeThresholdPct

            guard didChange else {
                return CapturedFrame(
                    imagePath: nil,
                    diffPercent: diffPct,
                    width: targetWidth,
                    height: targetHeight,
                    didChange: false
                )
            }

            previousSignature = signature
            try ensurePrivateDirectory(outputDirectory)
            let fileURL = outputDirectory.appendingPathComponent("frame_latest.jpg")
            guard writeJPEG(image: image, to: fileURL, quality: 0.72) else { return nil }
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: fileURL.path
            )
            previousImagePath = fileURL.path

            return CapturedFrame(
                imagePath: fileURL.path,
                diffPercent: diffPct,
                width: targetWidth,
                height: targetHeight,
                didChange: true
            )
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    func computeDiffPercent(previous: [UInt8]?, current: [UInt8]) -> Double {
        guard let previous, previous.count == current.count, !current.isEmpty else {
            return 100.0
        }
        var changed = 0
        let threshold: Int = 10
        for i in 0..<current.count {
            if abs(Int(current[i]) - Int(previous[i])) >= threshold {
                changed += 1
            }
        }
        let pct = (Double(changed) / Double(current.count)) * 100.0
        return min(100.0, max(0.0, (pct * 10.0).rounded() / 10.0))
    }

    #if canImport(ScreenCaptureKit)
    private func selectTargetDisplay(from displays: [SCDisplay]) -> SCDisplay? {
        if let mainID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
           let matched = displays.first(where: { $0.displayID == mainID }) {
            return matched
        }
        return displays.first
    }
    #endif

    private func ensurePrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        // attributesOfItem does not follow a final symlink, so a symlinked dir is detected here.
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let isRealDir = (attrs[.type] as? FileAttributeType) == .typeDirectory
        let ownerID = (attrs[.ownerAccountID] as? NSNumber)?.uint32Value
        guard isRealDir, ownerID == UInt32(getuid()) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o700)],
            ofItemAtPath: url.path
        )
    }

    /// Freefall SECURITY.md pattern: paint opaque black rectangles over password/secure fields
    /// in every frame BEFORE JPEG encoding so secrets never leave the device in pixels either.
    private func maskSensitiveRects(in image: CGImage, rects: [CGRect], displayRect: CGRect) -> CGImage {
        let width = image.width
        let height = image.height
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))

        let scaleX = Double(width) / max(1.0, displayRect.width)
        let scaleY = Double(height) / max(1.0, displayRect.height)
        for rect in rects {
            let localX = (rect.minX - displayRect.minX) * scaleX
            let localTopY = (rect.minY - displayRect.minY) * scaleY
            let w = rect.width * scaleX
            let h = rect.height * scaleY
            // Flip from top-left logical coordinates to CGContext bottom-left coordinates.
            let flippedY = Double(height) - localTopY - h
            let maskRect = CGRect(x: localX - 2, y: flippedY - 2, width: w + 4, height: h + 4)
            ctx.fill(maskRect)
        }
        return ctx.makeImage() ?? image
    }

    private func downsampleGrayscaleSignature(_ image: CGImage) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: gridWidth * gridHeight)
        guard let ctx = CGContext(
            data: &buffer,
            width: gridWidth,
            height: gridHeight,
            bitsPerComponent: 8,
            bytesPerRow: gridWidth,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return buffer
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: gridWidth, height: gridHeight))
        return buffer
    }

    private func writeJPEG(image: CGImage, to url: URL, quality: CGFloat) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
