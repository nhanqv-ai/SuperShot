import Foundation
import os

/// Centralized structured OSLog loggers for diagnosing lifecycle, capture, and overlay behavior.
public enum AppLogger {
    public static let subsystem = "com.supershot.SuperShot"

    public static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    public static let capture = Logger(subsystem: subsystem, category: "capture")
    public static let overlay = Logger(subsystem: subsystem, category: "overlay")
}
