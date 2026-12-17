import AppKit
import CoreGraphics
import ScreenCaptureKit

public struct CapturedScreen: @unchecked Sendable {
    public let displayID: CGDirectDisplayID
    public let image: CGImage
    public let screenFrame: CGRect

    public init(displayID: CGDirectDisplayID, image: CGImage, screenFrame: CGRect) {
        self.displayID = displayID
        self.image = image
        self.screenFrame = screenFrame
    }

    /// Converts a rectangle in top-left-origin image pixels to global AppKit points.
    public func globalRect(forImageRect imageRect: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0,
              screenFrame.width > 0, screenFrame.height > 0 else {
            return .zero
        }

        let horizontalScale = screenFrame.width / CGFloat(image.width)
        let verticalScale = screenFrame.height / CGFloat(image.height)

        return CGRect(
            x: screenFrame.minX + imageRect.minX * horizontalScale,
            y: screenFrame.maxY - imageRect.maxY * verticalScale,
            width: imageRect.width * horizontalScale,
            height: imageRect.height * verticalScale
        )
    }
}

public enum ScreenCaptureError: LocalizedError {
    case permissionRequired
    case noDisplaysAvailable
    case allDisplaysFailed

    public var errorDescription: String? {
        switch self {
        case .permissionRequired:
            return "Screen Recording permission is required to scan displays."
        case .noDisplaysAvailable:
            return "No displays are available for capture."
        case .allDisplaysFailed:
            return "Every display failed to capture. Check Screen Recording permission and try again."
        }
    }
}

@MainActor
public final class ScreenCaptureService {
    private var shareableContent: SCShareableContent?
    private var enumeratedAt = -Double.infinity
    private var displayFrames = [NSRect]()

    public init() {}

    /// Checks the current Screen Recording permission without showing a system prompt.
    public var hasScreenRecordingAccess: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Requests Screen Recording permission. Call only from an explicit user action.
    @discardableResult
    public func requestScreenRecordingAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Captures every connected display, excluding windows owned by this app.
    /// A display that fails is skipped while successfully captured displays are returned.
    public func captureScreens() async throws -> [CapturedScreen] {
        guard hasScreenRecordingAccess else {
            throw ScreenCaptureError.permissionRequired
        }

        let now = ProcessInfo.processInfo.systemUptime
        let frames = NSScreen.screens.map(\.frame)
        if shareableContent == nil || displayFrames != frames || now - enumeratedAt > 10 {
            shareableContent = try await SCShareableContent.current
            displayFrames = frames
            enumeratedAt = now
        }
        guard let content = shareableContent else { throw ScreenCaptureError.noDisplaysAvailable }
        guard !content.displays.isEmpty else {
            throw ScreenCaptureError.noDisplaysAvailable
        }

        let screensByDisplayID = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, NSScreen)? in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return nil
                }
                return (CGDirectDisplayID(number.uint32Value), screen)
            }
        )

        let ownBundleIdentifier = Bundle.main.bundleIdentifier
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        let ownApplication = content.applications.first { application in
            application.processID == ownProcessID || application.bundleIdentifier == ownBundleIdentifier
        }

        var capturedScreens: [CapturedScreen] = []
        capturedScreens.reserveCapacity(content.displays.count)

        for display in content.displays {
            guard let screen = screensByDisplayID[display.displayID] else {
                continue
            }

            let excludedApplications = ownApplication.map { [$0] } ?? []
            let filter = SCContentFilter(
                display: display,
                excludingApplications: excludedApplications,
                exceptingWindows: []
            )
            let configuration = makeConfiguration(for: screen)

            do {
                let image = try await captureImage(filter: filter, configuration: configuration)
                capturedScreens.append(
                    CapturedScreen(
                        displayID: display.displayID,
                        image: image,
                        screenFrame: screen.frame
                    )
                )
            } catch {
                continue
            }
        }

        guard !capturedScreens.isEmpty else {
            shareableContent = nil
            if screensByDisplayID.isEmpty {
                throw ScreenCaptureError.noDisplaysAvailable
            }
            throw ScreenCaptureError.allDisplaysFailed
        }

        return capturedScreens
    }

    private func makeConfiguration(for screen: NSScreen) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        // Use desktop points so equal-size windows remain comparable on displays
        // with different backing scales.
        configuration.width = max(1, Int(screen.frame.width.rounded()))
        configuration.height = max(1, Int(screen.frame.height.rounded()))
        configuration.showsCursor = false
        configuration.capturesAudio = false
        configuration.queueDepth = 1
        return configuration
    }

    private func captureImage(
        filter: SCContentFilter,
        configuration: SCStreamConfiguration
    ) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            ) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: ScreenCaptureError.allDisplaysFailed)
                }
            }
        }
    }
}
