import AppKit

enum StatusBarIcon {
    static func image(connected: Bool) -> NSImage {
        connected ? connectedImage : disconnectedImage
    }

    private static let connectedImage = makeImage(crossedOut: false)
    private static let disconnectedImage = makeImage(crossedOut: true)
    private static let pointSize = NSSize(width: 18, height: 18)

    private static func makeImage(crossedOut: Bool) -> NSImage {
        let image = NSImage(size: pointSize, flipped: false) { rect in
            drawLogo(in: rect)
            if crossedOut {
                drawSlash(in: rect)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawLogo(in rect: NSRect) {
        guard let logo = croppedLogo() else { return }
        let inset = rect.insetBy(dx: 1, dy: 2)
        let fitted = aspectFit(logo.size, in: inset)
        logo.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: 1)
    }

    private static func drawSlash(in rect: NSRect) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + 2, y: rect.maxY - 2))
        path.line(to: NSPoint(x: rect.maxX - 2, y: rect.minY + 2))
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        NSColor.black.setStroke()
        path.stroke()
    }

    private static func croppedLogo() -> NSImage? {
        guard
            let url = Bundle.main.url(forResource: "sennheiser-s", withExtension: "png"),
            let source = NSImage(contentsOf: url),
            let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let cropped = cropToOpaqueBounds(cgImage)
        else {
            return nil
        }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }

    private static func cropToOpaqueBounds(_ image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard
            let data = image.dataProvider?.data,
            let bytes = CFDataGetBytePtr(data)
        else {
            return image
        }

        let bytesPerPixel = max(image.bitsPerPixel / 8, 1)
        let bytesPerRow = image.bytesPerRow
        let alphaOffset = bytesPerPixel - 1
        var minX = width
        var minY = height
        var maxX = 0
        var maxY = 0

        for y in 0..<height {
            for x in 0..<width {
                let alpha = bytes[y * bytesPerRow + x * bytesPerPixel + alphaOffset]
                guard alpha > 10 else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }

        guard minX <= maxX, minY <= maxY else { return image }
        let padding = 8
        let crop = CGRect(
            x: max(minX - padding, 0),
            y: max(minY - padding, 0),
            width: min(maxX + padding, width - 1) - max(minX - padding, 0) + 1,
            height: min(maxY + padding, height - 1) - max(minY - padding, 0) + 1
        )
        return image.cropping(to: crop)
    }

    private static func aspectFit(_ size: NSSize, in rect: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let fitted = NSSize(width: size.width * scale, height: size.height * scale)
        return NSRect(
            x: rect.midX - fitted.width / 2,
            y: rect.midY - fitted.height / 2,
            width: fitted.width,
            height: fitted.height
        )
    }
}
