import AppKit

/// Cached pet composites exclude transparent padding, while the parent layer
/// keeps the original anchor, animation pivot and hit geometry.
struct PetArtworkFrame {
    let image: CGImage
    let pixels: CGRect // Image coordinates (top left), within the full raster.
    let width: Int
    let height: Int
    var bytes: Int { image.bytesPerRow * image.height }

    init(_ full: CGImage) {
        width = full.width; height = full.height
        // BubbleDrawing produces premultiplied little-endian BGRA8.
        guard full.bitmapInfo.rawValue == (CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
              let data = full.dataProvider?.data, let source = CFDataGetBytePtr(data) else {
            image = full; pixels = CGRect(x: 0, y: 0, width: width, height: height); return
        }
        let bytesPerRow = full.bytesPerRow
        var minY = height, maxY = -1
        // 1. Find top non-transparent row.
        for y in 0..<height {
            let row = source.advanced(by: y * bytesPerRow)
            var found = false
            var x = 0
            while x < width {
                if row[x * 4 + 3] != 0 { found = true; break }
                x += 1
            }
            if found { minY = y; break }
        }
        var minX = 0, maxX = 0
        if minY < height {
            // 2. Find bottom non-transparent row.
            for y in stride(from: height - 1, through: minY, by: -1) {
                let row = source.advanced(by: y * bytesPerRow)
                var found = false
                var x = 0
                while x < width {
                    if row[x * 4 + 3] != 0 { found = true; break }
                    x += 1
                }
                if found { maxY = y; break }
            }
            // 3. Scan inward from left and right edges, skipping opaque interior pixels.
            minX = width
            maxX = -1
            for y in minY...maxY {
                let row = source.advanced(by: y * bytesPerRow)
                var x = 0
                while x < minX {
                    if row[x * 4 + 3] != 0 { minX = x; break }
                    x += 1
                }
                x = width - 1
                while x > maxX {
                    if row[x * 4 + 3] != 0 { maxX = x; break }
                    x -= 1
                }
            }
        } else {
            minY = 0; maxY = 0
        }
        let w = maxX-minX+1, h = maxY-minY+1
        var cropped = Data(count: w * h * 4)
        cropped.withUnsafeMutableBytes { destination in
            for y in 0..<h {
                memcpy(destination.baseAddress!.advanced(by: y*w*4), source.advanced(by: (y+minY)*bytesPerRow+minX*4), w*4)
            }
        }
        image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w*4,
            space: full.colorSpace!, bitmapInfo: full.bitmapInfo, provider: CGDataProvider(data: cropped as CFData)!,
            decode: nil, shouldInterpolate: full.shouldInterpolate, intent: full.renderingIntent)!
        pixels = CGRect(x: minX, y: minY, width: w, height: h)
    }
    func layerFrame(in full: CGRect) -> CGRect {
        CGRect(x: full.minX + pixels.minX * full.width / CGFloat(width),
               y: full.minY + (CGFloat(height)-pixels.maxY) * full.height / CGFloat(height),
               width: pixels.width * full.width / CGFloat(width), height: pixels.height * full.height / CGFloat(height))
    }
    /// Development diagnostics reconstruct padding without retaining it per frame.
    func expanded() -> CGImage {
        if image.width == width && image.height == height { return image }
        var full = Data(count: width*height*4)
        let data = image.dataProvider!.data!, source = CFDataGetBytePtr(data)!
        full.withUnsafeMutableBytes { destination in
            for y in 0..<image.height {
                memcpy(destination.baseAddress!.advanced(by: ((y+Int(pixels.minY))*width+Int(pixels.minX))*4),
                       source.advanced(by: y*image.bytesPerRow), image.width*4)
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width*4,
            space: image.colorSpace!, bitmapInfo: image.bitmapInfo, provider: CGDataProvider(data: full as CFData)!,
            decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent)!
    }
}

struct PetArtworkConfiguration: Hashable {
    let generation: Int
    let width: Double
    let height: Double
    let placement: String
}

/// Authored identity survives decoded-image eviction; no object address or
/// string description needs to be rebuilt before an unchanged-frame check.
struct PetArtworkKey: Hashable {
    enum Renderer: Hashable { case authored, layered, vector }
    let renderer: Renderer
    let configuration: PetArtworkConfiguration
    let frame: String?
    let trackingClip: String?
    let trackingIndex: Int?
    let gazeX: Int
    let gazeY: Int
    let blink: Bool
    let responding: Bool
    let badgeID: String?
    let badgeBundle: String?
    let badgeAccuracy: String?
    let badgeOpacity: Int
    let navigation: String?
}

final class PetArtworkCache<Key: Hashable> {
    private struct Entry { let frame: PetArtworkFrame; var access: UInt64 }
    private var entries: [Key: Entry] = [:]
    private var access: UInt64 = 0
    private(set) var bytes = 0
    let budget = 8 * 1024 * 1024
    func removeAll() { entries.removeAll(); bytes = 0 }
    func frame(key: Key, draw: () -> CGImage) -> PetArtworkFrame {
        access &+= 1
        if var entry = entries[key] { entry.access = access; entries[key] = entry; return entry.frame }
        let frame = PetArtworkFrame(draw())
        guard frame.bytes <= budget else { return frame }
        while bytes+frame.bytes > budget, let oldest = entries.min(by: { $0.value.access < $1.value.access })?.key {
            bytes -= entries.removeValue(forKey: oldest)!.frame.bytes
        }
        entries[key] = Entry(frame: frame, access: access); bytes += frame.bytes
        return frame
    }
}
