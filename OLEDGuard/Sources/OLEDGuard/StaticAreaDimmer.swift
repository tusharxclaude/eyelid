import AppKit
import CoreMedia
import QuartzCore
import ScreenCaptureKit

/// Darkens the parts of each display that haven't changed for a while, using
/// a tiny capture stream per display and a click-through overlay. Main queue
/// only.
final class StaticAreaDimmer {
    private static let retryInterval: TimeInterval = 10

    private var displays: [CGDirectDisplayID: DimmedDisplay] = [:]
    /// Outlives `stop`, so that a failing stream isn't retried in a hurry.
    private var failedAt: [CGDirectDisplayID: TimeInterval] = [:]
    private var monitors: [Any] = []
    private var preferences = Preferences()
    /// Global, top-left origin, as the window server reports them.
    private var excludedRects: [CGRect] = []

    deinit {
        stop()
    }

    /// Safe to call repeatedly; the app does so every second.
    func update(preferences: Preferences, screens: [NSScreen], isSuspended: Bool) {
        guard preferences.dimStaticAreas, !isSuspended, !screens.isEmpty, ScreenCapture.isAllowed else {
            return stop()
        }
        self.preferences = preferences

        var wanted: [CGDirectDisplayID: NSScreen] = [:]
        for screen in screens {
            if let id = screen.displayID { wanted[id] = screen }
        }
        for (id, display) in displays where wanted[id]?.frame != display.frame {
            display.stop()
            displays[id] = nil
        }
        let now = CACurrentMediaTime()
        for (id, screen) in wanted {
            let display = displays[id] ?? DimmedDisplay(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
            display.onFailure = { [weak self] in self?.failedAt[id] = CACurrentMediaTime() }
            displays[id] = display
            if !display.isRunning, failedAt[id].map({ now - $0 >= Self.retryInterval }) ?? true {
                display.start()
            }
        }

        excludedRects = Self.windowRects(of: preferences.staticDimExcludedApps)
        startMonitoringPointer()
        render()
    }

    private func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        displays.values.forEach { $0.stop() }
        displays.removeAll()
    }

    private func render() {
        let pointer = NSEvent.mouseLocation
        let now = CACurrentMediaTime()
        for display in displays.values {
            display.render(at: now, preferences: preferences, pointer: pointer, excluded: excludedRects)
        }
    }

    private func startMonitoringPointer() {
        guard monitors.isEmpty else { return }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            self?.render()
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.render()
            return event
        }) {
            monitors.append(local)
        }
    }

    private static func windowRects(of bundleIdentifiers: [String]) -> [CGRect] {
        let pids = Set(bundleIdentifiers.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).map(\.processIdentifier)
        })
        guard !pids.isEmpty,
              let windows = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]]
        else { return [] }
        return windows.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
    }
}

/// The overlay, stream and history of one display. Thrown away when dimming
/// is suspended, so history starts over on resume.
private final class DimmedDisplay {
    private static let pixelsPerCell = 4
    private static let ease: TimeInterval = 1
    private static let lift: TimeInterval = 0.15

    let id: CGDirectDisplayID
    let frame: NSRect
    var onFailure: () -> Void = {}
    private(set) var isRunning = false

    private let window: WarningWindow
    private let layer = CALayer()
    private var model: StaticAreaModel
    private var shown: [Float]
    private var stream: SCStream?
    private var output: LuminanceOutput?
    /// Tells late callbacks of an abandoned stream apart.
    private var generation = 0
    private let queue = DispatchQueue(label: "com.oledguard.dimmer", qos: .utility)

    init(id: CGDirectDisplayID, frame: NSRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        model = StaticAreaModel(displaySize: frame.size)
        shown = Array(repeating: 0, count: model.cellCount)

        window = WarningWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        // Over the menu bar, under the warning and the blackout.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        window.contentView = root
        layer.frame = root.bounds
        layer.contentsScale = scale
        layer.contentsGravity = .resize
        layer.magnificationFilter = .linear
        root.layer?.addSublayer(layer)
        window.orderFrontRegardless()
    }

    func start() {
        isRunning = true
        generation += 1
        let generation = self.generation
        ScreenCapture.displayFilter(id) { [weak self] filter in
            DispatchQueue.main.async {
                self?.startStream(filter: filter, generation: generation)
            }
        }
    }

    private func startStream(filter: SCContentFilter?, generation: Int) {
        guard generation == self.generation else { return }
        guard let filter else { return fail(generation: generation) }

        let configuration = SCStreamConfiguration()
        configuration.width = model.columns * Self.pixelsPerCell
        configuration.height = model.rows * Self.pixelsPerCell
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.capturesAudio = false

        let output = LuminanceOutput(
            columns: model.columns, rows: model.rows,
            onFrame: { [weak self] luminance in
                DispatchQueue.main.async {
                    guard let self, generation == self.generation else { return }
                    self.model.update(luminance: luminance, at: CACurrentMediaTime())
                }
            },
            onStop: { [weak self] in
                DispatchQueue.main.async { self?.fail(generation: generation) }
            }
        )
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
        } catch {
            return fail(generation: generation)
        }
        self.stream = stream
        self.output = output
        stream.startCapture { [weak self] error in
            DispatchQueue.main.async {
                // Stopped while still starting: stop again, now that it runs.
                guard let self, generation == self.generation else {
                    stream.stopCapture { _ in }
                    return
                }
                if error != nil { self.fail(generation: generation) }
            }
        }
    }

    private func fail(generation: Int) {
        guard generation == self.generation else { return }
        endStream()
        // Without frames, everything would look unchanged.
        model = StaticAreaModel(displaySize: frame.size)
        show(Array(repeating: 0, count: model.cellCount))
        onFailure()
    }

    private func endStream() {
        generation += 1
        isRunning = false
        stream?.stopCapture { _ in }
        stream = nil
        output = nil
    }

    func stop() {
        endStream()
        window.orderOut(nil)
    }

    /// `pointer` is in AppKit's global coordinates.
    func render(at time: TimeInterval, preferences: Preferences, pointer: NSPoint, excluded: [CGRect]) {
        let bounds = CGDisplayBounds(id)
        guard bounds.width > 0, bounds.height > 0 else { return }
        let local = CGPoint(x: (pointer.x - frame.minX) / frame.width, y: (frame.maxY - pointer.y) / frame.height)
        let rects = excluded.map {
            CGRect(
                x: ($0.minX - bounds.minX) / bounds.width, y: ($0.minY - bounds.minY) / bounds.height,
                width: $0.width / bounds.width, height: $0.height / bounds.height
            )
        }
        show(model.alphas(
            at: time, delay: preferences.staticDimDelay, strength: Float(preferences.staticDimStrength),
            pointer: local, excluded: rects
        ))
    }

    private func show(_ alphas: [Float]) {
        guard alphas != shown else { return }
        let isLifting = zip(alphas, shown).contains { $0 < $1 }
        shown = alphas
        let image = Self.image(alphas: alphas, columns: model.columns, rows: model.rows)

        let fade = CABasicAnimation(keyPath: "contents")
        fade.fromValue = layer.presentation()?.contents ?? layer.contents
        fade.toValue = image
        fade.duration = isLifting ? Self.lift : Self.ease
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        layer.add(fade, forKey: "contents")
        CATransaction.commit()
    }

    /// Black, one pixel per cell.
    private static func image(alphas: [Float], columns: Int, rows: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        for (index, alpha) in alphas.enumerated() {
            pixels[index * 4 + 3] = UInt8((min(max(alpha, 0), 1) * 255).rounded())
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

/// Reduces each frame to mean luminance per grid cell, on the capture queue.
private final class LuminanceOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    private let columns: Int
    private let rows: Int
    private let onFrame: ([Float]) -> Void
    private let onStop: () -> Void

    init(columns: Int, rows: Int, onFrame: @escaping ([Float]) -> Void, onStop: @escaping () -> Void) {
        self.columns = columns
        self.rows = rows
        self.onFrame = onFrame
        self.onStop = onStop
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = ScreenCapture.completeFrame(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        var sums = [Float](repeating: 0, count: columns * rows)
        var counts = [Float](repeating: 0, count: columns * rows)
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * bytesPerRow + x * 4
                let cell = y * rows / height * columns + x * columns / width
                // BGRA, Rec. 709 weights.
                let blue = 0.0722 * Float(bytes[offset])
                let green = 0.7152 * Float(bytes[offset + 1])
                let red = 0.2126 * Float(bytes[offset + 2])
                sums[cell] += (red + green + blue) / 255
                counts[cell] += 1
            }
        }
        onFrame(zip(sums, counts).map { $1 > 0 ? $0 / $1 : 0 })
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStop()
    }
}
