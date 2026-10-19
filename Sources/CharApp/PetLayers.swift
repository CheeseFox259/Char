import AppKit
import QuartzCore
import CharPlatform
import CharCore

/// The same authored coordinate system as the raster adapter. Only changed
/// textures upload; eyes move inside fixed eye sockets on the shared pose tree.
@MainActor final class PetLayers {
    let layer = CALayer()
    private let body = CALayer()
    private let tracking = CALayer()
    private let head = CALayer()
    private struct MaskKey: Equatable { let canvas: CGRect; let rect: CGRect; let ellipse: Bool }
    private var eyes: [(host: CALayer, image: CALayer, mask: CAShapeLayer, key: MaskKey?)] = []
    private struct Texture { let source: NSImage; let image: CGImage }
    private var images: [ObjectIdentifier: Texture] = [:]
    private var usedImages = Set<ObjectIdentifier>()
    var currentTextureBytes: Int {
        var seen = Set<ObjectIdentifier>()
        return images.values.reduce(0) { total, image in
            total + (seen.insert(ObjectIdentifier(image.image)).inserted ? image.image.bytesPerRow * image.image.height : 0)
        }
    }
    init() {
        layer.addSublayer(body); layer.addSublayer(tracking); tracking.addSublayer(head)
    }
    func hideAndReleaseTextures() {
        guard !layer.isHidden else { return }
        layer.isHidden = true; body.contents = nil; head.contents = nil
        for eye in eyes { eye.image.contents = nil }
        images.removeAll(); usedImages.removeAll()
    }
    private func setImage(_ image: NSImage?, on target: CALayer) {
        let cg = image.flatMap { image -> CGImage? in
            let id = ObjectIdentifier(image)
            usedImages.insert(id)
            if let cached = images[id] { return cached.image }
            let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            if let cg { images[id] = Texture(source: image, image: cg) }; return cg
        }
        if target.contents as AnyObject? !== cg as AnyObject? {
            target.contents = cg; PerformanceWork.count("texture_uploads")
            PerformanceWork.count("texture_upload_bytes", by: cg.map { $0.bytesPerRow * $0.height } ?? 0)
        }
    }
    func update(body image: NSImage, pose: PetSkinPose?, imageRect: CGRect, canvas: CGRect,
                gaze: NSPoint, frame: PetSkinTrackingFrame?, rotation: Double, placement: PetPlacement, runtime: CompanionRuntime) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer {
            images = images.filter { usedImages.contains($0.key) }
            CATransaction.commit()
        }
        // This dictionary only retains textures used by the CURRENT picture.
        // Source cache budgets remain authoritative for other asset frames.
        usedImages.removeAll(keepingCapacity: true)
        if layer.bounds != canvas { layer.bounds = canvas }
        let center = CGPoint(x: canvas.midX, y: canvas.midY)
        if layer.position != center { layer.position = center }
        let orientation = CGAffineTransform(rotationAngle: rotation * .pi / 180).scaledBy(x: pose?.mirrorX == true ? -1 : 1, y: 1)
        if layer.affineTransform() != orientation { layer.setAffineTransform(orientation) }
        if body.frame != imageRect { body.frame = imageRect }; setImage(image, on: body)
        if tracking.bounds != canvas { tracking.bounds = canvas }
        var g = runtime.authoredGaze(gaze, placement: placement)
        var affine = CGAffineTransform.identity
        var valid = true
        if let t = frame?.transform {
            let normalized = CGAffineTransform(a: t[0], b: t[1], c: t[2], d: t[3], tx: t[4], ty: t[5])
            valid = abs(normalized.a * normalized.d - normalized.b * normalized.c) > 0.000001
            if valid {
                // B A B^-1: normalized top-left to AppKit y-up.
                let x = imageRect.minX, y = imageRect.maxY, w = imageRect.width, h = imageRect.height
                affine = CGAffineTransform(a: normalized.a, b: -h / w * normalized.b,
                    c: -w / h * normalized.c, d: normalized.d,
                    tx: x - normalized.a * x + w / h * normalized.c * y + w * normalized.tx,
                    ty: y + h / w * normalized.b * x - normalized.d * y - h * normalized.ty)
                let inv = normalized.inverted()
                g = NSPoint(x: inv.a * g.x - inv.c * g.y, y: -inv.b * g.x + inv.d * g.y)
                g.x = min(1, max(-1, g.x)); g.y = min(1, max(-1, g.y))
            }
        }
        // The authored affine is expressed around the origin, rather than CA's center.
        tracking.anchorPoint = .zero; tracking.position = .zero
        if tracking.affineTransform() != affine { tracking.setAffineTransform(affine) }
        tracking.isHidden = !valid || pose?.tracking == nil || (frame?.opacity ?? 1) == 0
        let state = frame?.state.flatMap { pose?.tracking?.states?[$0] }
        let authoredHead = frame?.state == nil ? pose?.tracking?.head : state?.head
        let authoredEyes = (frame?.state == nil ? pose?.tracking?.eyes : state?.eyes) ?? []
        func rect(_ r: PetSkinRegion) -> CGRect {
            CGRect(x: imageRect.minX + r.x * imageRect.width,
                   y: imageRect.minY + (1 - r.y - r.height) * imageRect.height,
                   width: r.width * imageRect.width, height: r.height * imageRect.height)
        }
        // Compatibility with the raster adapter: NSImage.draw's default
        // fraction=1 overrides CGContext alpha. Zero still hides tracking above.
        // Changing this to a fade belongs to an explicit appearance change.
        let opacity: Float = 1
        if let authoredHead {
            let horizontal = g.x > 0.25 ? "e" : g.x < -0.25 ? "w" : ""
            let vertical = g.y > 0.25 ? "n" : g.y < -0.25 ? "s" : ""
            let direction = vertical + horizontal
            head.frame = rect(authoredHead.rect); head.opacity = opacity
            setImage(runtime.appearanceAsset(authoredHead.poses[direction.isEmpty ? "center" : direction] ?? authoredHead.poses["center"]), on: head)
        } else { head.contents = nil }
        while eyes.count < authoredEyes.count {
            let host = CALayer(), image = CALayer(), mask = CAShapeLayer()
            host.addSublayer(image); tracking.addSublayer(host); eyes.append((host, image, mask, nil))
        }
        while eyes.count > authoredEyes.count { eyes.removeLast().host.removeFromSuperlayer() }
        for (index, eye) in authoredEyes.enumerated() {
            let layers = eyes[index]
            if layers.host.frame != canvas { layers.host.frame = canvas }
            if let clip = eye.clipRegion {
                let key = MaskKey(canvas: canvas, rect: rect(clip), ellipse: clip.shape == "ellipse")
                if layers.key != key {
                    layers.mask.frame = canvas
                    layers.mask.path = key.ellipse ? CGPath(ellipseIn: key.rect, transform: nil) : CGPath(rect: key.rect, transform: nil)
                    eyes[index].key = key
                    PerformanceWork.count("mask_updates")
                }
                if layers.host.mask == nil { layers.host.mask = layers.mask }
            } else { layers.host.mask = nil; eyes[index].key = nil }
            let eyeRect = rect(eye.rect).offsetBy(dx: g.x * (eye.travelX ?? 0.025) * imageRect.width,
                                                dy: g.y * (eye.travelY ?? 0.025) * imageRect.height)
            if layers.image.frame != eyeRect { layers.image.frame = eyeRect }
            layers.image.opacity = opacity
            setImage(runtime.appearanceAsset(eye.image), on: layers.image)
        }
    }
}
