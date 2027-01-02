import CoreGraphics
import CoreImage
import CoreText
import Foundation
import HmunmawiStudio

/// Texts and cards drawn once each, then laid over the video. Positions count from the top left of 1080x1920.
enum Overlay {
    static let width = 1080, height = 1920
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let background = CGColor(srgbRed: 5 / 255, green: 9 / 255, blue: 12 / 255, alpha: 1)
    static let green = CGColor(srgbRed: 0x32 / 255, green: 0xD7 / 255, blue: 0x4B / 255, alpha: 1)
    static let yellow = CGColor(srgbRed: 0xF5 / 255, green: 0xC4 / 255, blue: 0x14 / 255, alpha: 1)
    static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    enum Look { case caption, label, title, line, note
        var size: CGFloat { switch self { case .caption: 55; case .label: 37; case .title: 126; case .line: 45; case .note: 57 } }
        var color: CGColor { switch self { case .line: Overlay.green; case .note: Overlay.yellow; default: Overlay.white } }
        var outline: CGFloat { self == .caption ? 6 : 0 }
        var box: CGFloat { self == .label ? 14 : 0 }
    }

    private static func context(_ w: Int, _ h: Int) throws -> CGContext {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw StudioError("There isn't enough memory to draw the text.")
        }
        return c
    }

    private static func placed(_ c: CGContext, centre: CGPoint) throws -> CIImage {
        guard let image = c.makeImage() else { throw StudioError("There isn't enough memory to draw the text.") }
        // Whole pixels, so the text stays sharp. Core Image counts from the bottom.
        let x = (centre.x - CGFloat(image.width) / 2).rounded(), y = (CGFloat(height) - centre.y - CGFloat(image.height) / 2).rounded()
        return CIImage(cgImage: image, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: x, y: y))
    }

    /// One line of text around a middle point, made smaller when it would be wider than the video allows.
    static func text(_ string: String, _ look: Look, centreY: CGFloat) throws -> CIImage? {
        let string = string.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !string.isEmpty else { return nil }
        func line(_ size: CGFloat) -> CTLine {
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
            return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        var size = look.size
        var drawn = line(size)
        var wide = CGFloat(CTLineGetTypographicBounds(drawn, &ascent, &descent, nil))
        let most = CGFloat(width) - 80 - 2 * max(look.box, look.outline)
        if wide > most {
            size *= most / wide
            drawn = line(size)
            wide = CGFloat(CTLineGetTypographicBounds(drawn, &ascent, &descent, nil))
        }
        let edge = max(look.box, look.outline + 4)
        let c = try context(Int((wide + 2 * edge).rounded(.up)), Int((ascent + descent + 2 * edge).rounded(.up)))
        if look.box > 0 {
            c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.53))
            c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        }
        let origin = CGPoint(x: edge, y: edge + descent)
        c.setLineJoin(.round)
        if look.outline > 0 {
            let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            // A soft shadow two points down, then the outline, then the letters.
            for (shift, color) in [(CGFloat(2), black.copy(alpha: 0.5)!), (0, black)] {
                c.setTextDrawingMode(.stroke); c.setLineWidth(look.outline * 2); c.setStrokeColor(color)
                c.textPosition = CGPoint(x: origin.x + shift, y: origin.y - shift)
                CTLineDraw(drawn, c)
            }
        }
        c.setTextDrawingMode(.fill); c.setFillColor(look.color); c.textPosition = origin
        CTLineDraw(drawn, c)
        return try placed(c, centre: CGPoint(x: CGFloat(width) / 2, y: centreY))
    }

    /// A picture with round corners, its top left at x, y.
    static func card(_ image: CGImage, crop: [Int]?, x: Int, y: Int, width w: Int, radius: CGFloat) throws -> CIImage {
        var image = image
        if let crop {
            guard crop.count == 4, crop[2] > 0, crop[3] > 0,
                  CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(CGRect(x: crop[0], y: crop[1], width: crop[2], height: crop[3])),
                  let part = image.cropping(to: CGRect(x: crop[0], y: crop[1], width: crop[2], height: crop[3])) else {
                throw StudioError("The chosen part of the app screen is outside the picture.")
            }
            image = part
        }
        guard (20...width).contains(w), (0..<width).contains(x), (0..<height).contains(y) else { throw StudioError("The app screen is placed outside the video.") }
        let h = Int((Double(image.height) * Double(w) / Double(image.width)).rounded())
        guard h >= 1, h <= height else { throw StudioError("The app screen is too tall for the video.") }
        let c = try context(w, h)
        let box = CGRect(x: 0, y: 0, width: w, height: h)
        let r = min(radius, CGFloat(min(w, h)) / 2)
        c.addPath(CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil)); c.clip()
        c.interpolationQuality = .high
        c.draw(image, in: box)
        return try placed(c, centre: CGPoint(x: CGFloat(x) + CGFloat(w) / 2, y: CGFloat(y) + CGFloat(h) / 2))
    }

    /// Keeps a moving picture of this size in round corners, its top left at x, y.
    static func mask(x: Int, y: Int, width w: Int, height h: Int, radius: CGFloat) throws -> CIImage {
        let c = try context(w, h)
        c.setFillColor(white)
        c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: radius, cornerHeight: radius, transform: nil)); c.fillPath()
        return try placed(c, centre: CGPoint(x: CGFloat(x) + CGFloat(w) / 2, y: CGFloat(y) + CGFloat(h) / 2))
    }

    static func rectangle(x: Int, y: Int, width w: Int, height h: Int, color: CGColor) throws -> CIImage {
        let c = try context(w, h)
        c.setFillColor(color); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return try placed(c, centre: CGPoint(x: CGFloat(x) + CGFloat(w) / 2, y: CGFloat(y) + CGFloat(h) / 2))
    }

    static func plainBackground() throws -> CIImage { try rectangle(x: 0, y: 0, width: width, height: height, color: background) }

    static func endCard(_ end: StudioProject.EndCard, icon: CGImage) throws -> CIImage {
        var image = try plainBackground()
        var layers: [CIImage?] = []
        layers.append(try card(icon, crop: nil, x: 390, y: 350, width: 300, radius: 66))
        layers.append(try text(end.name, .title, centreY: 815))
        layers.append(try rectangle(x: 450, y: 958, width: 180, height: 8, color: green))
        layers.append(try text(end.line, .line, centreY: 1035))
        layers.append(try text(end.note, .note, centreY: 1190))
        for layer in layers.compactMap({ $0 }) { image = layer.composited(over: image) }
        return image
    }
}
