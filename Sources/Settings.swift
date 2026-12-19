import CoreGraphics
import Foundation

enum ClockSize: String, CaseIterable {
    case small
    case medium
    case large
    case extraLarge

    var title: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        case .extraLarge: return "特大"
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .small: return 24
        case .medium: return 34
        case .large: return 48
        case .extraLarge: return 68
        }
    }

    var tileWidth: CGFloat {
        switch self {
        case .small: return 46
        case .medium: return 64
        case .large: return 90
        case .extraLarge: return 126
        }
    }

    var tileHeight: CGFloat {
        switch self {
        case .small: return 40
        case .medium: return 56
        case .large: return 78
        case .extraLarge: return 110
        }
    }

    var secondsFontSize: CGFloat {
        switch self {
        case .small: return 11
        case .medium: return 14
        case .large: return 20
        case .extraLarge: return 28
        }
    }

    var secondsGap: CGFloat {
        switch self {
        case .small: return 4
        case .medium: return 5
        case .large: return 6
        case .extraLarge: return 8
        }
    }

    var secondsAreaWidth: CGFloat {
        switch self {
        case .small: return 18
        case .medium: return 22
        case .large: return 31
        case .extraLarge: return 44
        }
    }

    var secondsTopOffset: CGFloat {
        switch self {
        case .small: return 2.5
        case .medium: return 3.5
        case .large: return 5
        case .extraLarge: return 7
        }
    }

    var dividerThickness: CGFloat {
        switch self {
        case .small: return 0.75
        case .medium: return 1.0
        case .large: return 1.25
        case .extraLarge: return 1.75
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .small: return 8
        case .medium: return 10
        case .large: return 13
        case .extraLarge: return 16
        }
    }

    var tileGap: CGFloat {
        switch self {
        case .small: return 5
        case .medium: return 7
        case .large: return 9
        case .extraLarge: return 12
        }
    }

    var shadowBlur: CGFloat {
        switch self {
        case .small: return 4
        case .medium: return 6
        case .large: return 7
        case .extraLarge: return 8
        }
    }
}

final class ClockSettings {
    private enum Keys {
        static let showSeconds = "MiniClock.showSeconds"
        static let isBold = "MiniClock.isBold"
        static let size = "MiniClock.size"
        static let isAnchoredTopRight = "MiniClock.isAnchoredTopRight"
        static let customTopRightX = "MiniClock.customTopRightX"
        static let customTopRightY = "MiniClock.customTopRightY"
    }

    private let defaults = UserDefaults.standard

    var showSeconds: Bool {
        get { defaults.object(forKey: Keys.showSeconds) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Keys.showSeconds) }
    }

    var isBold: Bool {
        get { defaults.object(forKey: Keys.isBold) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Keys.isBold) }
    }

    var size: ClockSize {
        get {
            guard let raw = defaults.string(forKey: Keys.size),
                  let parsed = ClockSize(rawValue: raw) else {
                return .medium
            }
            return parsed
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.size) }
    }

    var isAnchoredTopRight: Bool {
        get { defaults.object(forKey: Keys.isAnchoredTopRight) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.isAnchoredTopRight) }
    }

    var customTopRight: CGPoint? {
        get {
            guard let x = defaults.object(forKey: Keys.customTopRightX) as? Double,
                  let y = defaults.object(forKey: Keys.customTopRightY) as? Double else {
                return nil
            }
            return CGPoint(x: x, y: y)
        }
        set {
            if let point = newValue {
                defaults.set(Double(point.x), forKey: Keys.customTopRightX)
                defaults.set(Double(point.y), forKey: Keys.customTopRightY)
            } else {
                defaults.removeObject(forKey: Keys.customTopRightX)
                defaults.removeObject(forKey: Keys.customTopRightY)
            }
        }
    }
}
