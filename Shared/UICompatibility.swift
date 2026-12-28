import Foundation

// MARK: - SF Symbol Compatibility

/// Single-API lookup for Montage-specific SF Symbols with guaranteed iOS 15 fallbacks.
public nonisolated final class SystemSymbolCompatibility: Sendable {
  public static let shared = SystemSymbolCompatibility()

  public init() {}

  public var photoStack: String {
    if #available(iOS 16, *) {
      "photo.stack"
    } else {
      "photo.on.rectangle.angled"
    }
  }

  public var videoStack: String {
    if #available(iOS 16, *) {
      "film.stack"
    } else {
      "film"
    }
  }

  public var videoStackFill: String {
    if #available(iOS 16, *) {
      "film.stack.fill"
    } else {
      "film.fill"
    }
  }

  public var privacyPolicy: String {
    if #available(iOS 18, *) {
      "questionmark.text.page"
    } else {
      "doc.text"
    }
  }

  public var playbackSpeed: String {
    if #available(iOS 17, *) {
      return "gauge.with.dots.needle.67percent"
    } else {
      return "speedometer"
    }
  }
}
