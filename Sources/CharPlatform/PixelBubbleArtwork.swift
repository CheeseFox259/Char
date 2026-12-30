import AppKit

/// Pixelates standard bubble artwork by downsampling to a coarse grid and
/// upscaling with nearest-neighbor interpolation, preserving the default
/// bubble structure, colors, and layout.
@MainActor public enum PixelBubbleArtwork {
    public nonisolated static let defaultGrid = 22

    public static func pixelate(_ image: NSImage, grid: Int = defaultGrid, scale: CGFloat = 2) -> NSImage {
        let size = image.size.width > 0 && image.size.height > 0 ? image.size : NSSize(width: 44, height: 44)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let cgSource = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let lowRes = CGContext(
                  data: nil, width: grid, height: grid, bitsPerComponent: 8,
                  bytesPerRow: grid * 4, space: colorSpace, bitmapInfo: bitmapInfo
              ) else {
            return image
        }
        lowRes.interpolationQuality = .medium
        lowRes.draw(cgSource, in: CGRect(x: 0, y: 0, width: grid, height: grid))

        guard let quantized = lowRes.makeImage() else { return image }

        let outWidth = max(1, Int(size.width * scale))
        let outHeight = max(1, Int(size.height * scale))
        guard let highRes = CGContext(
            data: nil, width: outWidth, height: outHeight, bitsPerComponent: 8,
            bytesPerRow: outWidth * 4, space: colorSpace, bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        highRes.interpolationQuality = .none
        highRes.draw(quantized, in: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))

        guard let outCG = highRes.makeImage() else { return image }
        let result = NSImage(cgImage: outCG, size: size)
        result.cacheMode = .never
        return result
    }
}
