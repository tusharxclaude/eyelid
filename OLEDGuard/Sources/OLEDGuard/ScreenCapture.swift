import AppKit
import CoreImage
import CoreMedia
import ScreenCaptureKit

/// Everything that needs Screen Recording. Captured pixels stay in memory and
/// are never written anywhere.
enum ScreenCapture {
    private static let timeout: TimeInterval = 1
    private static let imageContext = CIContext()

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    static func request() {
        _ = CGRequestScreenCaptureAccess()
    }

    /// `completion` runs once, on the main queue; nil on failure, without
    /// permission or after a timeout. Call on the main queue.
    static func snapshot(of screen: NSScreen, completion: @escaping (CGImage?) -> Void) {
        // ScreenCaptureKit prompts when called without permission.
        guard isAllowed, let displayID = screen.displayID else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let configuration = SCStreamConfiguration()
        configuration.width = Int((screen.frame.width * screen.backingScaleFactor).rounded())
        configuration.height = Int((screen.frame.height * screen.backingScaleFactor).rounded())
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false

        var finished = false
        var grabber: FrameGrabber?
        let finish: (CGImage?) -> Void = { image in
            guard !finished else { return }
            finished = true
            grabber?.stop()
            grabber = nil
            completion(image)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }

        displayFilter(displayID) { filter in
            DispatchQueue.main.async {
                guard !finished else { return }
                guard let filter else { return finish(nil) }
                let deliver: (CGImage?) -> Void = { image in
                    DispatchQueue.main.async { finish(image) }
                }
                if #available(macOS 14, *) {
                    SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, _ in
                        deliver(image)
                    }
                } else {
                    let frameGrabber = FrameGrabber(deliver: deliver)
                    grabber = frameGrabber
                    frameGrabber.start(filter: filter, configuration: configuration)
                }
            }
        }
    }

    /// A display without this app's own windows. `completion` runs on an
    /// arbitrary queue. Check `isAllowed` first.
    static func displayFilter(_ displayID: CGDirectDisplayID, completion: @escaping (SCContentFilter?) -> Void) {
        // Off-screen windows are listed too, so that this app is always found.
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, _ in
            guard let content, let display = content.displays.first(where: { $0.displayID == displayID }) else {
                return completion(nil)
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let own = content.applications.filter { $0.processID == ownPID }
            completion(SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []))
        }
    }

    /// The pixels of a stream sample, unless it only says nothing changed.
    static func completeFrame(_ sampleBuffer: CMSampleBuffer) -> CVPixelBuffer? {
        guard sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete
        else { return nil }
        return CMSampleBufferGetImageBuffer(sampleBuffer)
    }

    /// One frame of a stream, for macOS 13, which has no screenshot call.
    private final class FrameGrabber: NSObject, SCStreamOutput, SCStreamDelegate {
        private let deliver: (CGImage?) -> Void
        private let queue = DispatchQueue(label: "com.oledguard.snapshot")
        private var captureStream: SCStream?

        init(deliver: @escaping (CGImage?) -> Void) {
            self.deliver = deliver
        }

        func start(filter: SCContentFilter, configuration: SCStreamConfiguration) {
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            do {
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            } catch {
                return deliver(nil)
            }
            captureStream = stream
            stream.startCapture { [deliver] error in
                if error != nil { deliver(nil) }
            }
        }

        func stop() {
            captureStream?.stopCapture { _ in }
            captureStream = nil
        }

        func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, let pixels = ScreenCapture.completeFrame(sampleBuffer) else { return }
            let image = CIImage(cvPixelBuffer: pixels)
            deliver(ScreenCapture.imageContext.createCGImage(image, from: image.extent))
        }

        func stream(_ stream: SCStream, didStopWithError error: Error) {
            deliver(nil)
        }
    }
}
