import SwiftUI
#if canImport(UIKit)
import UIKit.UIGestureRecognizerSubclass
#endif

/// Watches the window the notices stand in for something done in it, and
/// sends them off as `NoticeDismissal` says: a click or a touch anywhere
/// but on them and, on the Mac, a key or Escape. It is laid out behind the
/// notices, as large as they are, and takes no clicks itself.
///
/// A keyboard's keys do not reach a gesture recognizer on iOS, so there
/// Escape is a keyboard shortcut of the strip's own and other keys leave
/// the notices be.
#if os(macOS)
struct NoticeActionCatcher: NSViewRepresentable {
    /// The notices shown in full: a change starts the wait again.
    var newest: [Notice.ID]
    var dismiss: () -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }

    func updateNSView(_ view: Catcher, context: Context) {
        view.dismiss = dismiss
        view.show(newest)
    }

    static func dismantleNSView(_ view: Catcher, coordinator: ()) {
        view.stopWatching()
    }

    final class Catcher: NSView {
        var dismiss: () -> Void = {}
        private var newest: [Notice.ID] = []
        /// Since when the newest notice has stood in front.
        private var since = ContinuousClock.now
        /// Whether the last click landed on the notices.
        private var isEngaged = false
        private var monitor: Any?
        private var observer: (any NSObjectProtocol)?

        private static let escape: UInt16 = 53
        private static let tab: UInt16 = 48

        func show(_ newest: [Notice.ID]) {
            guard newest != self.newest else { return }
            self.newest = newest
            since = .now
            isEngaged = false
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard let window else { return }
            since = .now
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
            ) { [weak self] event in
                // A mouse event has no key to ask for.
                let isKey = event.type == .keyDown
                let (number, location) = (event.windowNumber, event.locationInWindow)
                let (keyCode, isRepeat) = isKey ? (event.keyCode, event.isARepeat) : (0, false)
                let isTaken = MainActor.assumeIsolated {
                    self?.take(
                        isKey: isKey, windowNumber: number, location: location, keyCode: keyCode, isRepeat: isRepeat
                    ) ?? false
                }
                return isTaken ? nil : event
            }
            // Once the window is in front again, what stands in it has
            // still to be read.
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.since = .now }
            }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }

        /// Takes an event of this window's. Returns whether it was for the
        /// notices alone, and goes no further.
        private func take(isKey: Bool, windowNumber: Int, location: NSPoint, keyCode: UInt16, isRepeat: Bool) -> Bool {
            // A sheet, a menu or a popover over the window is a window of
            // its own: what is done there is not done here.
            guard let window, window.windowNumber == windowNumber else { return false }
            let action: NoticeDismissal.Action
            if isKey {
                action = keyCode == Self.escape ? .escape : .key(movesFocus: keyCode == Self.tab, isRepeat: isRepeat)
            } else {
                isEngaged = convert(bounds, to: nil).contains(location)
                action = .pointer(onNotices: isEngaged)
            }
            // Behind another window, or brought forward by this very click:
            // what stands in it has not stood in front at all.
            let stood: Duration = window.isKeyWindow ? ContinuousClock.now - since : .zero
            switch NoticeDismissal.response(to: action, stoodFor: stood, isEngaged: isEngaged) {
            case .leave:
                return false
            case .dismiss:
                dismiss()
                return false
            case .dismissAndConsume:
                dismiss()
                return true
            }
        }
    }
}
#else
struct NoticeActionCatcher: UIViewRepresentable {
    /// The notices shown in full: a change starts the wait again.
    var newest: [Notice.ID]
    var dismiss: () -> Void

    func makeUIView(context: Context) -> Catcher { Catcher() }

    func updateUIView(_ view: Catcher, context: Context) {
        view.dismiss = dismiss
        view.show(newest)
    }

    static func dismantleUIView(_ view: Catcher, coordinator: ()) {
        view.stopWatching()
    }

    final class Catcher: UIView {
        var dismiss: () -> Void = {}
        private var newest: [Notice.ID] = []
        /// Since when the newest notice has stood on screen.
        private var since = ContinuousClock.now
        /// Whether the last touch landed on the notices.
        private var isEngaged = false
        private let watcher = Watcher()
        private var observer: (any NSObjectProtocol)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            watcher.catcher = self
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func show(_ newest: [Notice.ID]) {
            guard newest != self.newest else { return }
            self.newest = newest
            since = .now
            isEngaged = false
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stopWatching()
            guard let window else { return }
            since = .now
            window.addGestureRecognizer(watcher)
            // Once the app is in front again, what stands in the window
            // has still to be read.
            observer = NotificationCenter.default.addObserver(
                forName: UIScene.didActivateNotification, object: window.windowScene, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.since = .now }
            }
        }

        func stopWatching() {
            watcher.view?.removeGestureRecognizer(watcher)
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }

        fileprivate func touched(_ touch: UITouch) {
            // A sheet or a menu is in the same window, in a layer of its
            // own over this one: what is done there is not done here.
            guard let touched = touch.view, Self.layer(of: touched) === Self.layer(of: self) else { return }
            isEngaged = bounds.contains(touch.location(in: self))
            let response = NoticeDismissal.response(
                to: .pointer(onNotices: isEngaged), stoodFor: ContinuousClock.now - since, isEngaged: isEngaged
            )
            // The touch goes on to what it was for.
            if response != .leave { dismiss() }
        }

        /// The view right under the window that holds `view`: the window's
        /// own content, or what is presented over it.
        private static func layer(of view: UIView) -> UIView {
            var layer = view
            while let above = layer.superview, !(above is UIWindow) { layer = above }
            return layer
        }
    }

    /// Sees each touch begin in its window and takes none: it fails at
    /// once, so nothing waits for it or is cancelled by it.
    final class Watcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        weak var catcher: Catcher?

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = touches.first { catcher?.touched(touch) }
            state = .failed
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
#endif
