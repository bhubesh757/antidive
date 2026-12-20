import AppKit
import CoreGraphics
import Foundation

/// Monitors global and local double-Esc and physical mouse-move/drag overrides (< 150 ms target).
/// Ignores synthetic CGEvents tagged with `AntiDiveConstants.syntheticEventUserData`.
final class KillSwitchMonitor {
    private let doubleEscWindowSeconds: TimeInterval
    private let mouseMoveThresholdPx: CGFloat
    private let lock = NSLock()

    private var _isAborted = false
    private var lastEscTimestamp: TimeInterval?
    private var lastMouseLocation: NSPoint?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var onAbort: (() -> Void)?

    init(doubleEscWindowSeconds: TimeInterval = 0.45, mouseMoveThresholdPx: CGFloat = 12.0) {
        self.doubleEscWindowSeconds = doubleEscWindowSeconds
        self.mouseMoveThresholdPx = mouseMoveThresholdPx
    }

    var isAborted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isAborted
    }

    func hasInputMonitoringPermission() -> Bool {
        CGPreflightListenEventAccess()
    }

    func reset() {
        lock.lock()
        _isAborted = false
        lastEscTimestamp = nil
        lastMouseLocation = NSEvent.mouseLocation
        lock.unlock()
    }

    func start(onAbort: @escaping () -> Void) {
        stop()
        lock.lock()
        self.onAbort = onAbort
        lock.unlock()
        reset()

        let mouseMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.processKeyEvent(event)
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.processKeyEvent(event)
            return event
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMask) { [weak self] event in
            self?.processMouseEvent(event)
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseMask) { [weak self] event in
            self?.processMouseEvent(event)
            return event
        }
    }

    func stop() {
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        globalKeyMonitor = nil
        localKeyMonitor = nil
        globalMouseMonitor = nil
        localMouseMonitor = nil
    }

    private func isSynthetic(_ event: NSEvent) -> Bool {
        guard let cgEvent = event.cgEvent else { return false }
        return cgEvent.getIntegerValueField(.eventSourceUserData) == AntiDiveConstants.syntheticEventUserData
    }

    private func processKeyEvent(_ event: NSEvent) {
        if isSynthetic(event) { return }
        // Virtual key code 53 is Escape on macOS.
        guard event.keyCode == 53 else { return }
        handleEscapePress()
    }

    private func processMouseEvent(_ event: NSEvent) {
        let location = NSEvent.mouseLocation
        if isSynthetic(event) {
            lock.lock()
            lastMouseLocation = location
            lock.unlock()
            return
        }
        handleMouseMoved(to: location)
    }

    private func handleEscapePress() {
        let now = Date().timeIntervalSince1970
        var callback: (() -> Void)?
        lock.lock()
        if let prev = lastEscTimestamp, (now - prev) <= doubleEscWindowSeconds {
            if !_isAborted {
                _isAborted = true
                callback = onAbort
            }
            lastEscTimestamp = nil
        } else {
            lastEscTimestamp = now
        }
        lock.unlock()

        callback?()
    }

    private func handleMouseMoved(to location: NSPoint) {
        var callback: (() -> Void)?
        lock.lock()
        if !_isAborted {
            if let prev = lastMouseLocation {
                let dx = location.x - prev.x
                let dy = location.y - prev.y
                if hypot(dx, dy) >= mouseMoveThresholdPx {
                    _isAborted = true
                    callback = onAbort
                }
            } else {
                lastMouseLocation = location
            }
        }
        lock.unlock()

        callback?()
    }
}
