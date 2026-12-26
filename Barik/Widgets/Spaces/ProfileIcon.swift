import AppKit

/// The icon configured for one browser profile
/// (`window.profile-icons.<profile name>`).
struct ProfileIcon: Equatable {
    enum Style: String {
        /// The app's icon in other colors.
        case colors
        /// An image on a white tile instead of the app's icon.
        case image
    }

    var style: Style
    /// Gradient from the top left to the bottom right, as `#RRGGBB`.
    var colors: [String]
    var imagePath: String?

    init(config: ConfigData) {
        style = config["style"]?.stringValue.flatMap(Style.init) ?? .colors
        colors = config["colors"]?.arrayValue?.compactMap(\.stringValue) ?? []
        imagePath = config["image"]?.stringValue
    }

    /// Icons by profile name.
    static func configured(in config: ConfigData) -> [String: ProfileIcon] {
        let icons =
            config["window"]?.dictionaryValue?["profile-icons"]?.dictionaryValue
        return icons?.compactMapValues { value in
            value.dictionaryValue.map(ProfileIcon.init)
        } ?? [:]
    }

    /// The icon to show for `window`: its profile's, or else the app's.
    static func icon(
        for window: AnyWindow, appName: String, config: ConfigData
    ) -> NSImage? {
        let appIcon = IconCache.shared.icon(for: appName)
        guard let appIcon,
            let profile = VivaldiProfiles.shared.profileByWindow[window.id],
            let profileIcon = configured(in: config)[profile]
        else { return appIcon }
        return profileIcon.rendered(from: appIcon, appName: appName)
    }

    // MARK: - Rendering

    private static let cache = NSCache<NSString, NSImage>()
    private static let pixels = 128

    private func rendered(from appIcon: NSImage, appName: String) -> NSImage {
        let key = "\(appName)|\(style)|\(colors)|\(imagePath ?? "")" as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        let icon =
            switch style {
            case .colors: recolored(appIcon)
            case .image: tile()
            }
        // Unusable settings leave the app's icon as it is.
        let result = icon ?? appIcon
        Self.cache.setObject(result, forKey: key)
        return result
    }

    /// Replaces the icon's saturated parts with the gradient. White and gray
    /// parts, such as the logo's background, stay as they are.
    private func recolored(_ appIcon: NSImage) -> NSImage? {
        let stops = colors.compactMap(Self.rgb)
        guard !stops.isEmpty, stops.count == colors.count else { return nil }

        return Self.draw { context, rect in
            appIcon.draw(in: rect)
            guard let data = context.data else { return }
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            for y in 0..<context.height {
                for x in 0..<context.width {
                    let pixel = bytes + y * context.bytesPerRow + x * 4
                    let alpha = Double(pixel[3])
                    guard alpha > 0 else { continue }
                    let high = Double(max(pixel[0], pixel[1], pixel[2]))
                    let low = Double(min(pixel[0], pixel[1], pixel[2]))
                    // The app's own colors are rarely fully saturated.
                    let amount = high > 0 ? min(1, (high - low) / high * 1.1) : 0
                    // Mostly vertical; stretched, as the corners are empty.
                    let position =
                        (Double(x) * 0.35 + Double(y) * 0.65)
                        / Double(context.width) * 1.3 - 0.15
                    let color = Self.color(at: position, in: stops)
                    for channel in 0..<3 {
                        let neutral = high * (1 - amount)
                        let value = color[channel] * alpha * amount + neutral
                        pixel[channel] = UInt8(min(alpha, max(0, value)))
                    }
                }
            }
        }
    }

    private func tile() -> NSImage? {
        guard let imagePath,
            let image = NSImage(
                contentsOfFile: (imagePath as NSString).expandingTildeInPath),
            image.size.width > 0, image.size.height > 0
        else { return nil }

        return Self.draw { _, rect in
            // Same margins as macOS app icons.
            let tile = rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.1)
            let radius = tile.width * 0.225
            let shape = NSBezierPath(
                roundedRect: tile, xRadius: radius, yRadius: radius)
            NSColor.white.setFill()
            shape.fill()
            shape.addClip()

            let area = tile.insetBy(dx: tile.width * 0.09, dy: tile.height * 0.09)
            let scale = min(
                area.width / image.size.width, area.height / image.size.height)
            let size = NSSize(
                width: image.size.width * scale, height: image.size.height * scale)
            image.draw(
                in: NSRect(
                    x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                    width: size.width, height: size.height))
        }
    }

    private static func draw(_ body: (CGContext, NSRect) -> Void) -> NSImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(
            cgContext: context, flipped: false)
        body(context, rect)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { NSImage(cgImage: $0, size: rect.size) }
    }

    private static func rgb(_ hex: String) -> [Double]? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit),
            let value = Int(digits, radix: 16)
        else { return nil }
        return [16, 8, 0].map { Double(value >> $0 & 0xFF) / 255 }
    }

    private static func color(at position: Double, in stops: [[Double]]) -> [Double] {
        guard stops.count > 1 else { return stops[0] }
        let scaled = min(max(position, 0), 1) * Double(stops.count - 1)
        let index = min(Int(scaled), stops.count - 2)
        let fraction = scaled - Double(index)
        return zip(stops[index], stops[index + 1]).map {
            $0 * (1 - fraction) + $1 * fraction
        }
    }
}
