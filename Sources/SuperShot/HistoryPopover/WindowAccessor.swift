import AppKit
import SwiftUI

/// Window accessor view helper for obtaining the hosting NSWindow in SwiftUI.
/// Defers and deduplicates window callbacks onto the next main-queue turn so
/// SwiftUI @State updates never execute synchronously during updateNSView.
public struct WindowAccessor: NSViewRepresentable {
    public let onWindow: (NSWindow?) -> Void

    public init(onWindow: @escaping (NSWindow?) -> Void) {
        self.onWindow = onWindow
    }

    public func makeNSView(context: Context) -> NSView {
        let view = WindowObserverView()
        view.onWindowChange = onWindow
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        guard let observer = nsView as? WindowObserverView else { return }
        observer.onWindowChange = onWindow
        if let window = observer.window {
            observer.reportWindowIfNeeded(window)
        }
    }
}

public final class WindowObserverView: NSView {
    public var onWindowChange: ((NSWindow?) -> Void)?
    private weak var lastReportedWindow: NSWindow?
    private var hasReportedWindow: Bool = false

    public func reportWindowIfNeeded(_ window: NSWindow?) {
        if hasReportedWindow && lastReportedWindow === window {
            return
        }
        hasReportedWindow = true
        lastReportedWindow = window
        DispatchQueue.main.async { [weak self, weak window] in
            self?.onWindowChange?(window)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportWindowIfNeeded(self.window)
    }
}
