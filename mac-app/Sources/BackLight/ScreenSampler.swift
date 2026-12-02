import CoreMedia
import ScreenCaptureKit

/// Streams tiny downscaled frames of one or more displays and reports the average color (0–255 per channel).
/// The GPU does the downscaling, so this stays cheap; a static screen produces no frames at all.
final class ScreenSampler: NSObject, SCStreamOutput, SCStreamDelegate {
    enum SamplerError: LocalizedError {
        case noDisplay
        var errorDescription: String? { "Display not available" }
    }

    var onColor: ((Double, Double, Double) -> Void)?
    var onError: ((Error) -> Void)?

    private var streams: [SCStream] = []
    private let queue = DispatchQueue(label: "backlight.screen-sampler")

    // Only touched on `queue`.
    private var slots: [ObjectIdentifier: Int] = [:]
    private var weights: [Double] = []
    private var averages: [(r: Double, g: Double, b: Double)?] = []

    /// Callers must not run start/stop concurrently (AppModel chains them).
    func start(displayIDs: [CGDirectDisplayID], fps: Int32 = 10) async throws {
        await stop()

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let displays = content.displays.filter { displayIDs.contains($0.displayID) }
        guard !displays.isEmpty else { throw SamplerError.noDisplay }

        var newStreams: [SCStream] = []
        var newSlots: [ObjectIdentifier: Int] = [:]
        for (i, display) in displays.enumerated() {
            let config = SCStreamConfiguration()
            config.width = 128
            config.height = 72
            config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = false
            config.queueDepth = 3

            let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                                  configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            newStreams.append(stream)
            newSlots[ObjectIdentifier(stream)] = i
        }

        queue.sync {
            slots = newSlots
            weights = displays.map { Double($0.width * $0.height) }
            averages = Array(repeating: nil, count: displays.count)
        }
        streams = newStreams
        for stream in newStreams { try await stream.startCapture() }
    }

    func stop() async {
        let old = streams
        streams = []
        for stream in old { try? await stream.stopCapture() }
        queue.sync {
            slots = [:]
            weights = []
            averages = []
        }
    }

    // MARK: SCStreamOutput (runs on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let slot = slots[ObjectIdentifier(stream)], slot < averages.count,
              let pixels = sampleBuffer.imageBuffer else { return }

        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels)?.assumingMemoryBound(to: UInt8.self) else { return }

        let width = CVPixelBufferGetWidth(pixels)
        let height = CVPixelBufferGetHeight(pixels)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixels)
        var r: UInt64 = 0, g: UInt64 = 0, b: UInt64 = 0
        for y in 0..<height {
            var px = base + y * rowBytes
            for _ in 0..<width {
                b += UInt64(px[0]); g += UInt64(px[1]); r += UInt64(px[2]) // BGRA
                px += 4
            }
        }
        let n = Double(width * height)
        guard n > 0 else { return }
        averages[slot] = (Double(r) / n, Double(g) / n, Double(b) / n)

        // Combine displays weighted by their size (like mss's "all monitors" grab).
        var total = 0.0, cr = 0.0, cg = 0.0, cb = 0.0
        for (i, avg) in averages.enumerated() {
            guard let avg else { continue }
            total += weights[i]
            cr += avg.r * weights[i]; cg += avg.g * weights[i]; cb += avg.b * weights[i]
        }
        guard total > 0 else { return }
        onColor?(cr / total, cg / total, cb / total)
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }
}
