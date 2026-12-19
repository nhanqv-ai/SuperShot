import Foundation
import AppKit
import CoreGraphics
import CoreText
import SuperShotCore
import SuperShot

/// Regression test suite for crash & silent termination fixes:
/// 1. macOS Automatic Termination / Sudden Termination opt-out (Info.plist + runtime guard)
/// 2. Structured os.Logger lifecycle logging
/// 3. Pure CoreText overlay text measurement & rendering (eliminating NSCoreTypesetter/TAttributes::ApplyFont crash)
/// 4. WindowAccessor asynchronous, deduplicated delivery (eliminating SwiftUI "Modifying state during view update")
public struct StabilityRegressionTests {

    public static func run(projectRoot: URL) {
        TestHarness.startSuite("Stability & Crash Regression Tests")

        testInfoPlistDisablesAutomaticAndSuddenTermination(projectRoot: projectRoot)
        testAppDelegateResidentLifecycleProtection()
        testAppLoggerSubsystemConfiguration()
        testOverlayTextRendererCachingAndMeasurement()
        testOverlayTextRendererDrawingAndStress()
        testCaptureOverlayContentViewDrawLifecycle()
        testWindowAccessorDefersAndDeduplicatesCallbacks()
    }

    // MARK: - 1. Info.plist Automatic/Sudden Termination Guard

    private static func testInfoPlistDisablesAutomaticAndSuddenTermination(projectRoot: URL) {
        print("  --- Section 1: Info.plist Automatic & Sudden Termination Opt-Out ---")
        let plistURL = projectRoot.appendingPathComponent("Sources/SuperShot/App/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            TestHarness.assertTrue(false, "Info.plist should be readable and valid property list")
            return
        }

        let autoTerm = dict["NSSupportsAutomaticTermination"] as? Bool
        TestHarness.assertEqual(autoTerm, false, "Info.plist must set NSSupportsAutomaticTermination = false")

        let suddenTerm = dict["NSSupportsSuddenTermination"] as? Bool
        TestHarness.assertEqual(suddenTerm, false, "Info.plist must set NSSupportsSuddenTermination = false")
    }

    // MARK: - 2. Runtime Resident Lifecycle Protection

    private static func testAppDelegateResidentLifecycleProtection() {
        print("  --- Section 2: Runtime Resident Lifecycle Protection ---")
        let delegate = AppDelegate()
        TestHarness.assertFalse(delegate.isAutomaticTerminationDisabled, "Guard flag starts false before configuration")

        delegate.configureResidentLifecycleProtection()
        TestHarness.assertTrue(delegate.isAutomaticTerminationDisabled, "configureResidentLifecycleProtection enables guard flag")
        TestHarness.assertNotNil(delegate.residentActivityToken, "configureResidentLifecycleProtection retains ProcessInfo activity token")
        TestHarness.assertFalse(
            ProcessInfo.processInfo.automaticTerminationSupportEnabled,
            "ProcessInfo.automaticTerminationSupportEnabled must be false"
        )

        // Idempotency check (must reuse same activity token)
        let firstToken = delegate.residentActivityToken
        delegate.configureResidentLifecycleProtection()
        TestHarness.assertTrue(delegate.isAutomaticTerminationDisabled, "Repeated guard configuration remains idempotent")
        TestHarness.assertTrue(delegate.residentActivityToken === firstToken, "Repeated guard configuration reuses existing activity token")
    }

    // MARK: - 3. Structured Lifecycle Logger

    private static func testAppLoggerSubsystemConfiguration() {
        print("  --- Section 3: AppLogger Subsystem Configuration ---")
        TestHarness.assertEqual(AppLogger.subsystem, "com.supershot.SuperShot", "AppLogger subsystem matches bundle identifier")
        AppLogger.lifecycle.debug("StabilityRegressionTests lifecycle probe")
        AppLogger.capture.debug("StabilityRegressionTests capture probe")
        AppLogger.overlay.debug("StabilityRegressionTests overlay probe")
        TestHarness.assertTrue(true, "AppLogger categories log cleanly")
    }

    // MARK: - 4. CoreText OverlayTextRenderer Caching & Measurement

    private static func testOverlayTextRendererCachingAndMeasurement() {
        print("  --- Section 4: CoreText OverlayTextRenderer Caching & Measurement ---")

        let f1 = OverlayTextRenderer.font(for: .dimensionBadge)
        let f2 = OverlayTextRenderer.font(for: .dimensionBadge)
        TestHarness.assertTrue(f1 === f2, "Dimension badge CTFont must be statically cached (identical reference)")

        let q1 = OverlayTextRenderer.font(for: .quickCopyPill)
        let q2 = OverlayTextRenderer.font(for: .quickCopyPill)
        TestHarness.assertTrue(q1 === q2, "Quick copy pill CTFont must be statically cached (identical reference)")

        let emptySize = OverlayTextRenderer.measure(text: "", style: .dimensionBadge)
        TestHarness.assertEqual(emptySize.width, 0, "Empty text measures width 0")
        TestHarness.assertEqual(emptySize.height, 0, "Empty text measures height 0")

        let dimSize = OverlayTextRenderer.measure(text: "1920 x 1080 px (16:9)", style: .dimensionBadge)
        TestHarness.assertTrue(dimSize.width > 60 && dimSize.width.isFinite, "Dimension badge text has positive finite width")
        TestHarness.assertTrue(dimSize.height > 8 && dimSize.height.isFinite, "Dimension badge text has positive finite height")

        let viText = "Keo de chon vung chup - Nhan Esc de huy (Sao chep)"
        let viSize = OverlayTextRenderer.measure(text: viText, style: .instructionBanner)
        TestHarness.assertTrue(viSize.width > 100 && viSize.width.isFinite, "Instruction banner measures positive finite width")
        TestHarness.assertTrue(viSize.height > 10 && viSize.height.isFinite, "Instruction banner measures positive finite height")
    }

    // MARK: - 5. CoreText Drawing (Non-Flipped, Flipped & Stress)

    private static func testOverlayTextRendererDrawingAndStress() {
        print("  --- Section 5: CoreText OverlayTextRenderer Drawing & Stress ---")
        let width = 260
        let height = 60
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        for flipped in [false, true] {
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            guard let ctx = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                TestHarness.assertTrue(false, "Failed to allocate offscreen CGContext")
                return
            }

            if flipped {
                ctx.translateBy(x: 0, y: CGFloat(height))
                ctx.scaleBy(x: 1, y: -1)
            }

            OverlayTextRenderer.drawCentered(
                text: "1920 x 1080 px (16:9)",
                in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)),
                style: .dimensionBadge,
                context: ctx,
                isFlipped: flipped
            )

            let nonZeroAlphaCount = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 0 }.count
            TestHarness.assertTrue(
                nonZeroAlphaCount > 50,
                "CoreText rendering (flipped=\(flipped)) must draw visible pixels (got \(nonZeroAlphaCount))"
            )
        }

        // High-frequency drag stress simulation (500 consecutive dimension badge measurements & draws)
        guard let stressCtx = CGContext(
            data: nil,
            width: 300,
            height: 40,
            bitsPerComponent: 8,
            bytesPerRow: 300 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            TestHarness.assertTrue(false, "Failed to allocate stress CGContext")
            return
        }

        for i in 1...500 {
            let text = SelectionBoxGeometry.formatDimensionBadge(
                width: CGFloat(100 + i),
                height: CGFloat(80 + (i % 200)),
                scaleFactor: CGFloat((i % 3) + 1),
                includeAspectRatio: true
            )
            let size = OverlayTextRenderer.measure(text: text, style: .dimensionBadge)
            if !(size.width > 0 && size.height > 0 && size.width.isFinite && size.height.isFinite) {
                TestHarness.assertTrue(false, "Stress iteration \(i) produced invalid size \(size)")
                return
            }
            OverlayTextRenderer.drawCentered(
                text: text,
                in: CGRect(x: 0, y: 0, width: 300, height: 40),
                style: .dimensionBadge,
                context: stressCtx,
                isFlipped: false
            )
        }
        TestHarness.assertTrue(true, "500 consecutive high-frequency CoreText badge draws succeeded without exception")
    }

    // MARK: - 6. CaptureOverlayContentView Draw Integration

    private static func testCaptureOverlayContentViewDrawLifecycle() {
        print("  --- Section 6: CaptureOverlayContentView Draw Integration ---")
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let imgCtx = CGContext(
            data: nil,
            width: 800,
            height: 600,
            bitsPerComponent: 8,
            bytesPerRow: 800 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let fullImage = imgCtx.makeImage() else {
            TestHarness.assertTrue(false, "Failed to build mock screen CGImage")
            return
        }

        let displayInfo = CaptureDisplayInfo(
            displayID: 1,
            name: "TestDisplay",
            cocoaFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
            cgBounds: CGRect(x: 0, y: 0, width: 800, height: 600),
            scaleFactor: 2.0,
            isMain: true,
            pixelSize: CGSize(width: 1600, height: 1200)
        )
        let captured = CapturedScreen(displayInfo: displayInfo, fullImage: fullImage)
        let view = CaptureOverlayContentView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600),
            capturedScreen: captured
        )

        guard let drawCtx = CGContext(
            data: nil,
            width: 800,
            height: 600,
            bitsPerComponent: 8,
            bytesPerRow: 800 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            TestHarness.assertTrue(false, "Failed to allocate offscreen draw context")
            return
        }

        let nsCtx = NSGraphicsContext(cgContext: drawCtx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        // 1. Empty selection draws instruction banner + crosshair
        view.currentMousePoint = CGPoint(x: 300, y: 300)
        view.draw(view.bounds)

        // 2. Active selection draws dimension badge + quick copy pill + HUD
        view.selectionRect = CGRect(x: 100, y: 120, width: 320, height: 180)
        view.showHUDNotification(text: "Rectangle (R)")
        view.draw(view.bounds)

        NSGraphicsContext.restoreGraphicsState()

        let badgeFrame = view.dimensionBadgeFrame()
        let copyFrame = view.quickCopyPillFrame()
        TestHarness.assertFalse(badgeFrame.isEmpty, "Dimension badge frame is non-empty for active selection")
        TestHarness.assertFalse(copyFrame.isEmpty, "Quick copy pill frame is non-empty for active selection")
        TestHarness.assertFalse(badgeFrame.intersects(copyFrame), "Dimension badge and Quick Copy pill do not overlap")
        view.cleanup()
    }

    // MARK: - 7. WindowAccessor Deferred & Deduplicated Callback

    private static func testWindowAccessorDefersAndDeduplicatesCallbacks() {
        print("  --- Section 7: WindowAccessor Async Delivery & Deduplication ---")
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        var callbackCount = 0
        var lastWindow: NSWindow?

        let observer = WindowObserverView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        observer.onWindowChange = { win in
            callbackCount += 1
            lastWindow = win
        }

        // Attach to window - must NOT fire synchronously during view hierarchy update
        window.contentView?.addSubview(observer)
        TestHarness.assertEqual(
            callbackCount,
            0,
            "WindowObserverView must defer onWindowChange asynchronously (not synchronously during view update)"
        )

        // Trigger repeated reportIfNeeded for same window
        observer.reportWindowIfNeeded(window)
        observer.reportWindowIfNeeded(window)
        TestHarness.assertEqual(
            callbackCount,
            0,
            "reportWindowIfNeeded must not fire synchronously"
        )

        // Drain main run loop until async callback delivers (bounded wait)
        let deadline = Date().addingTimeInterval(0.5)
        while callbackCount == 0 && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        // Pump one extra short slice to catch any unintended duplicate dispatch
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        TestHarness.assertEqual(
            callbackCount,
            1,
            "Same NSWindow must be reported exactly once after deduplication"
        )
        TestHarness.assertTrue(lastWindow === window, "Delivered NSWindow matches attached window")

        // Subsequent report for same window remains a no-op
        observer.reportWindowIfNeeded(window)
        let settleDeadline = Date().addingTimeInterval(0.05)
        while Date() < settleDeadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        TestHarness.assertEqual(callbackCount, 1, "Repeated updateNSView for same NSWindow must not re-fire callback")
    }
}
