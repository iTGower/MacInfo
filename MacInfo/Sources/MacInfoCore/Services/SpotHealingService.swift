import Foundation
import CoreGraphics
import AppKit

enum SpotHealingService {
    private static var cache: [String: CGImage] = [:]

    static func clearCache() {
        cache.removeAll()
    }

    static func heal(
        cgImage: CGImage,
        in rect: CGRect,
        isCircular: Bool,
        brushPoints: [CGPoint] = [],
        brushDiameter: CGFloat = 28,
        cacheKey: String? = nil
    ) -> CGImage? {
        if let key = cacheKey, let cached = cache[key] {
            return cached
        }

        let W = cgImage.width
        let H = cgImage.height
        guard W > 12, H > 12 else { return nil }

        let isBrush = !brushPoints.isEmpty
        let rawTarget: CGRect
        if isBrush {
            var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
            for pt in brushPoints {
                let px = pt.x * CGFloat(W)
                let py = pt.y * CGFloat(H)
                if px < minX { minX = px }; if px > maxX { maxX = px }
                if py < minY { minY = py }; if py > maxY { maxY = py }
            }
            let r = max(4, brushDiameter * 0.5)
            rawTarget = CGRect(x: minX - r, y: minY - r, width: (maxX - minX) + r * 2, height: (maxY - minY) + r * 2)
        } else {
            rawTarget = rect
        }

        let target = rawTarget.integral.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        let bw = Int(target.width)
        let bh = Int(target.height)
        guard bw >= 2, bh >= 2 else { return nil }

        // Оптимальный отступ контекста (120...240 px): сохраняет качество текстуры и ускоряет PatchMatch в 3-4 раза
        let pad = max(120, min(240, max(bw, bh)))
        let x0 = max(0, Int(target.minX) - pad)
        let y0 = max(0, Int(target.minY) - pad)
        let x1 = min(W, Int(target.maxX) + pad)
        let y1 = min(H, Int(target.maxY) + pad)
        let roiRect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        let rw = Int(roiRect.width)
        let rh = Int(roiRect.height)
        guard rw > 8, rh > 8, let roiCG = cgImage.cropping(to: roiRect) else { return nil }

        let stride = rw * 4
        var rgba = [UInt8](repeating: 0, count: rh * stride)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let roiCtx = CGContext(
            data: &rgba,
            width: rw,
            height: rh,
            bitsPerComponent: 8,
            bytesPerRow: stride,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        roiCtx.draw(roiCG, in: CGRect(x: 0, y: 0, width: rw, height: rh))

        var hole = [UInt8](repeating: 0, count: rw * rh)

        if isBrush {
            guard let maskCtx = CGContext(
                data: &hole,
                width: rw,
                height: rh,
                bitsPerComponent: 8,
                bytesPerRow: rw,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: 0
            ) else { return nil }
            maskCtx.setStrokeColor(gray: 1.0, alpha: 1.0)
            maskCtx.setFillColor(gray: 1.0, alpha: 1.0)
            maskCtx.setLineCap(.round)
            maskCtx.setLineJoin(.round)
            maskCtx.setLineWidth(max(4, brushDiameter))

            if brushPoints.count == 1 {
                let pt = brushPoints[0]
                let lx = pt.x * CGFloat(W) - roiRect.minX
                let ly = CGFloat(rh) - (pt.y * CGFloat(H) - roiRect.minY)
                let r = max(2, brushDiameter * 0.5)
                maskCtx.fillEllipse(in: CGRect(x: lx - r, y: ly - r, width: r * 2, height: r * 2))
            } else {
                maskCtx.beginPath()
                for (i, pt) in brushPoints.enumerated() {
                    let lx = pt.x * CGFloat(W) - roiRect.minX
                    let ly = CGFloat(rh) - (pt.y * CGFloat(H) - roiRect.minY)
                    if i == 0 { maskCtx.move(to: CGPoint(x: lx, y: ly)) }
                    else { maskCtx.addLine(to: CGPoint(x: lx, y: ly)) }
                }
                maskCtx.strokePath()
            }
            for i in 0..<hole.count where hole[i] > 32 { hole[i] = 255 }
        } else {
            let localTarget = target.offsetBy(dx: -roiRect.minX, dy: -roiRect.minY)
            let cx = localTarget.midX
            let cy = localTarget.midY
            let rx = max(1.0, localTarget.width * 0.5)
            let ry = max(1.0, localTarget.height * 0.5)
            for y in 0..<rh {
                for x in 0..<rw {
                    let px = CGFloat(x) + 0.5
                    let py = CGFloat(y) + 0.5
                    let inside: Bool
                    if isCircular {
                        let nx = (px - cx) / rx
                        let ny = (py - cy) / ry
                        inside = (nx * nx + ny * ny) <= 1.0
                    } else {
                        inside = localTarget.contains(CGPoint(x: px, y: py))
                    }
                    if inside { hole[y * rw + x] = 255 }
                }
            }
        }

        let res = rgba.withUnsafeMutableBytes { rgbaBuf -> Int32 in
            guard let rgbaPtr = rgbaBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return hole.withUnsafeBufferPointer { holeBuf -> Int32 in
                guard let holePtr = holeBuf.baseAddress else { return 0 }
                return patch_fill(rgbaPtr, stride, holePtr, rw, Int32(rw), Int32(rh), 0x5A17C0DE)
            }
        }
        guard res == 1, let healedROI = roiCtx.makeImage() else { return nil }

        guard let fullCtx = CGContext(
            data: nil,
            width: W,
            height: H,
            bitsPerComponent: 8,
            bytesPerRow: W * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        fullCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: W, height: H))
        fullCtx.draw(healedROI, in: CGRect(x: roiRect.minX, y: CGFloat(H) - roiRect.maxY, width: roiRect.width, height: roiRect.height))
        let out = fullCtx.makeImage()
        if let key = cacheKey, let result = out {
            if cache.count > 24 { cache.removeAll() }
            cache[key] = result
        }
        return out
    }
}
