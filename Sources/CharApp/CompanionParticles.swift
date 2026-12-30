import AppKit
import QuartzCore
import CharPlatform

/// Lightweight declarative Core Animation particle renderer.
/// WindowServer animates active `CAEmitterLayer` instances; no 60Hz Swift timer is needed.
@MainActor final class CompanionParticles {
    private static let maxConcurrentBursts = 4

    private struct AmbientEntry {
        let layer: CAEmitterLayer
        var spec: ResolvedParticleEmitter
        var isEmitting: Bool
        var position: CGPoint
        var span: CGSize
    }

    private var burstLayers: [CAEmitterLayer] = []
    private var ambientEntries: [String: AmbientEntry] = [:]
    private static var proceduralCache: [String: CGImage] = [:]

    var activeBurstLayerCount: Int { burstLayers.count }
    var activeAmbientKeys: Set<String> {
        Set(ambientEntries.filter { $0.value.isEmitting }.map(\.key))
    }

    func clearAll() {
        for layer in burstLayers { layer.removeFromSuperlayer() }
        burstLayers.removeAll()
        for (_, entry) in ambientEntries { entry.layer.removeFromSuperlayer() }
        ambientEntries.removeAll()
    }

    func emitBurst(
        _ spec: ResolvedParticleEmitter,
        position: CGPoint,
        in host: CALayer,
        runtime: CompanionRuntime,
        reducedMotion: Bool
    ) {
        guard !reducedMotion else { return }
        if burstLayers.count >= Self.maxConcurrentBursts {
            burstLayers.removeFirst().removeFromSuperlayer()
        }

        let pulseSeconds: Double = 0.05
        let emitter = CAEmitterLayer()
        emitter.emitterPosition = position
        emitter.emitterSize = CGSize(width: 10, height: 10)
        emitter.emitterShape = .circle
        emitter.emitterMode = .surface
        emitter.renderMode = .unordered
        emitter.beginTime = CACurrentMediaTime()
        emitter.actions = ["birthRate": NSNull(), "emitterPosition": NSNull(), "opacity": NSNull()]

        let cell = makeCell(from: spec, birthRate: Float(Double(max(1, spec.count)) / pulseSeconds), runtime: runtime)
        emitter.emitterCells = [cell]
        emitter.birthRate = 1
        host.addSublayer(emitter)
        burstLayers.append(emitter)

        DispatchQueue.main.asyncAfter(deadline: .now() + pulseSeconds) { [weak emitter] in
            guard let emitter else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            emitter.birthRate = 0
            CATransaction.commit()
        }

        let cleanupDelay = pulseSeconds + spec.lifetime + spec.lifetimeRange + 0.15
        DispatchQueue.main.asyncAfter(deadline: .now() + cleanupDelay) { [weak self, weak emitter] in
            guard let emitter else { return }
            emitter.removeFromSuperlayer()
            self?.burstLayers.removeAll { $0 === emitter }
        }
    }

    func syncAmbient(
        key: String,
        spec: ResolvedParticleEmitter?,
        active: Bool,
        position: CGPoint,
        span: CGSize = CGSize(width: 16, height: 16),
        in host: CALayer,
        runtime: CompanionRuntime,
        reducedMotion: Bool
    ) {
        guard active, !reducedMotion, let spec else {
            if var existing = ambientEntries[key] {
                if existing.isEmitting {
                    existing.isEmitting = false
                    ambientEntries[key] = existing
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    existing.layer.birthRate = 0
                    CATransaction.commit()
                    let layerRef = existing.layer
                    let fadeOut = existing.spec.lifetime + existing.spec.lifetimeRange + 0.15
                    DispatchQueue.main.asyncAfter(deadline: .now() + fadeOut) { [weak self, weak layerRef] in
                        guard let self, let layerRef else { return }
                        if self.ambientEntries[key]?.layer === layerRef, self.ambientEntries[key]?.isEmitting == false {
                            layerRef.removeFromSuperlayer()
                            self.ambientEntries.removeValue(forKey: key)
                        }
                    }
                }
            }
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if var existing = ambientEntries[key] {
            if existing.isEmitting,
               existing.layer.superlayer === host,
               existing.spec == spec,
               existing.position == position,
               existing.span == span,
               existing.layer.birthRate == 1 {
                return
            }
            if existing.layer.superlayer !== host {
                existing.layer.removeFromSuperlayer()
                host.addSublayer(existing.layer)
            }
            if existing.position != position {
                existing.position = position
                existing.layer.emitterPosition = position
            }
            if existing.span != span {
                existing.span = span
                existing.layer.emitterSize = span
            }
            if existing.spec != spec {
                existing.spec = spec
                existing.layer.emitterCells = [makeCell(from: spec, birthRate: Float(spec.birthRate), runtime: runtime)]
            }
            if !existing.isEmitting || existing.layer.birthRate != 1 {
                existing.layer.beginTime = CACurrentMediaTime()
                existing.layer.birthRate = 1
                existing.isEmitting = true
            }
            ambientEntries[key] = existing
            return
        }

        let emitter = CAEmitterLayer()
        emitter.emitterPosition = position
        emitter.emitterSize = span
        emitter.emitterShape = span.width > 24 || span.height > 24 ? .rectangle : .circle
        emitter.emitterMode = .outline
        emitter.renderMode = .unordered
        emitter.beginTime = CACurrentMediaTime()
        emitter.actions = ["birthRate": NSNull(), "emitterPosition": NSNull(), "emitterSize": NSNull()]
        emitter.emitterCells = [makeCell(from: spec, birthRate: Float(spec.birthRate), runtime: runtime)]
        emitter.birthRate = 1
        host.addSublayer(emitter)
        ambientEntries[key] = AmbientEntry(layer: emitter, spec: spec, isEmitting: true, position: position, span: span)
    }

    private func makeCell(from spec: ResolvedParticleEmitter, birthRate: Float, runtime: CompanionRuntime) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.birthRate = birthRate
        cell.lifetime = Float(spec.lifetime)
        cell.lifetimeRange = Float(spec.lifetimeRange)
        cell.velocity = CGFloat(spec.speed)
        cell.velocityRange = CGFloat(spec.speedRange)
        cell.emissionLongitude = CGFloat(spec.angle * .pi / 180)
        cell.emissionRange = CGFloat(spec.spread * .pi / 180)
        cell.xAcceleration = CGFloat(spec.accelerationX)
        cell.yAcceleration = CGFloat(spec.accelerationY)
        cell.scale = CGFloat(spec.scale)
        cell.scaleRange = CGFloat(spec.scaleRange)
        cell.scaleSpeed = CGFloat(spec.scaleSpeed)
        cell.alphaSpeed = Float(spec.alphaSpeed)
        cell.spin = CGFloat(spec.spin * .pi / 180)
        cell.spinRange = CGFloat(abs(spec.spin) * 0.35 * .pi / 180)

        if let customRef = spec.image,
           let customImg = runtime.appearanceAsset(customRef, maxPixels: 128)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            cell.contents = customImg
            if spec.color.uppercased() != "#FFFFFF" && spec.color.uppercased() != "#FFFFFFFF" {
                cell.color = runtime.appearanceColor(spec.color, fallback: .white).cgColor
            }
        } else {
            cell.contents = Self.proceduralSprite(shape: spec.shape)
            cell.color = runtime.appearanceColor(spec.color, fallback: .white).cgColor
        }
        return cell
    }

    private static func proceduralSprite(shape: String) -> CGImage {
        if let cached = proceduralCache[shape] { return cached }
        let dim = 32
        let img = BubbleDrawing.raster(size: NSSize(width: dim, height: dim)) {
            let center = CGPoint(x: 16, y: 16)
            switch shape {
            case "circle":
                let gradient = NSGradient(colorsAndLocations:
                    (NSColor.white, 0.0),
                    (NSColor.white.withAlphaComponent(0.75), 0.38),
                    (NSColor.white.withAlphaComponent(0.0), 1.0))
                gradient?.draw(in: NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 28, height: 28)), relativeCenterPosition: .zero)
            case "ring":
                let ring = NSBezierPath(ovalIn: NSRect(x: 4, y: 4, width: 24, height: 24))
                ring.lineWidth = 3.0
                NSColor.white.withAlphaComponent(0.9).setStroke()
                ring.stroke()
            case "star":
                let path = NSBezierPath()
                for i in 0..<10 {
                    let r: CGFloat = i.isMultiple(of: 2) ? 13.5 : 5.6
                    let angle = CGFloat(i) * .pi / 5 + .pi / 2
                    let pt = NSPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                    if i == 0 { path.move(to: pt) } else { path.line(to: pt) }
                }
                path.close()
                NSColor.white.setFill()
                path.fill()
            default: // "spark" 4-point flare
                let path = NSBezierPath()
                for i in 0..<8 {
                    let r: CGFloat = i.isMultiple(of: 2) ? 14.0 : 3.4
                    let angle = CGFloat(i) * .pi / 4
                    let pt = NSPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                    if i == 0 { path.move(to: pt) } else { path.line(to: pt) }
                }
                path.close()
                NSColor.white.setFill()
                path.fill()
            }
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        proceduralCache[shape] = img
        return img
    }
}
