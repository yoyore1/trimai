import Foundation

/// The shape of the finished video.
public enum OutputShape: String, Codable, Sendable, CaseIterable {
    case vertical, wide, portrait, square, original

    /// Width divided by height. Nil keeps the shape it was filmed in.
    public var ratio: Double? {
        switch self {
        case .vertical: 9.0 / 16
        case .wide: 16.0 / 9
        case .portrait: 4.0 / 5
        case .square: 1
        case .original: nil
        }
    }
}

/// Which part of the footage is seen when it has another shape than the video.
public struct Framing: Hashable, Codable, Sendable {
    /// Percentages of the room there is to move, from the left and from the top.
    public var x: Int
    public var y: Int
    /// The whole picture, with a blurred copy around it. Nil decides by the shapes.
    public var showsWhole: Bool?

    public init(x: Int = 50, y: Int = 50, showsWhole: Bool? = nil) { (self.x, self.y, self.showsWhole) = (x, y, showsWhole) }

    var isValid: Bool { (0...100).contains(x) && (0...100).contains(y) }

    /// Upright footage in a wide video would lose most of the person, and so would the other way round.
    public func showsWhole(_ footage: Double, in video: Double) -> Bool {
        showsWhole ?? (min(footage, video) < 0.9 && max(footage, video) > 1.1 && video > footage)
    }
}

/// How light the picture is. Fixed amounts, so it stays steady through a whole part.
public struct Light: Hashable, Codable, Sendable {
    public static let limits = -100...100

    public var brightness: Int
    public var contrast: Int
    public var warmth: Int

    public init(brightness: Int = 0, contrast: Int = 0, warmth: Int = 0) {
        (self.brightness, self.contrast, self.warmth) = (brightness, contrast, warmth)
    }

    public static let asFilmed = Light()
    var isValid: Bool { [brightness, contrast, warmth].allSatisfy(Self.limits.contains) }

    /// Brightness bends the middle tones, so white walls and black hair stay where they are.
    public var gamma: Double { pow(2, -Double(brightness) / 100) }
    public var contrastFactor: Double { 1 + Double(contrast) / 200 }
}

/// What was measured in some frames. All from 0 to 1.
public struct LightReading: Hashable, Codable, Sendable {
    /// Half the picture is darker than this.
    public let middle: Double
    /// Nearly the darkest and nearly the brightest parts.
    public let low: Double
    public let high: Double
    public let red: Double
    public let blue: Double

    public init(middle: Double, low: Double, high: Double, red: Double, blue: Double) {
        (self.middle, self.low, self.high, self.red, self.blue) = (middle, low, high, red, blue)
    }

    /// A bright face in front of a dark wall is a choice. A picture with nothing bright in it is a problem.
    public var isTooDark: Bool { middle < 0.22 && high < 0.55 }

    /// Careful on purpose: too little looks fine, and too much ruins skin and products.
    public var suggestion: Light {
        func settle(_ value: Double, _ limits: ClosedRange<Double>, ignoring small: Double) -> Int {
            abs(value) < small ? 0 : Int(min(max(value, limits.lowerBound), limits.upperBound).rounded())
        }
        let middle = min(max(middle, 0.02), 0.98)
        let target = isTooDark ? 0.4 : 0.45
        // The bright parts can only take so much before they wash out.
        let room = high > 0.7 ? 0.25 : high > 0.55 ? 0.45 : 0.6
        let wanted = -100 * log2(log(target) / log(middle)) * (middle < target ? room : 0.5)
        var light = Light(brightness: settle(wanted, -30...80, ignoring: 8))
        let spread = pow(max(high, 0.01), light.gamma) - pow(max(low, 0), light.gamma)
        light.contrast = settle((0.72 / max(spread, 0.3) - 1) * 120, 0...35, ignoring: 6)
        let cast = log2(max(red, 0.02) / max(blue, 0.02))
        light.warmth = cast > 0.8 ? settle((0.8 - cast) * 40, -30...0, ignoring: 4) : cast < -0.05 ? settle((-0.05 - cast) * 60, 0...30, ignoring: 4) : 0
        return light
    }
}

/// A place on the picture, in thousandths from the left and from the top.
public struct Spot: Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int

    public init(x: Int, y: Int) { (self.x, self.y) = (min(max(x, 0), 1000), min(max(y, 0), 1000)) }
    var isValid: Bool { (0...1000).contains(x) && (0...1000).contains(y) }
}

/// Where a photo or clip sits on top of the video.
public struct OnTop: Hashable, Codable, Sendable {
    public static let widths = 80...1000

    public var centre: Spot
    /// In thousandths of the picture's width. The height follows from the photo.
    public var width: Int

    public init(centre: Spot = Spot(x: 700, y: 300), width: Int = 420) {
        (self.centre, self.width) = (centre, min(max(width, Self.widths.lowerBound), Self.widths.upperBound))
    }
    var isValid: Bool { centre.isValid && Self.widths.contains(width) }
}
