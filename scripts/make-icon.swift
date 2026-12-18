#!/usr/bin/env swift
// make-icon.swift — draws the NotchClip app icon from scratch with Core Graphics.
//
// Usage: swift scripts/make-icon.swift <output-dir>
//
// Writes <output-dir>/AppIcon.iconset/*.png (every size drawn natively as
// vector artwork, not resampled) and then <output-dir>/AppIcon.icns via iconutil.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Helpers

/// All artwork is authored on a 1024 x 1024 grid with a top-left origin.
let grid: CGFloat = 1024

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

func white(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: srgb,
               colors: stops.map { $0.0 } as CFArray,
               locations: stops.map { $0.1 })!
}

/// Rounded rectangle with continuous ("squircle") corners. Each corner is a
/// superellipse quadrant sampled finely, which avoids the visible tangent break
/// of a circular arc meeting a straight edge.
func continuousRect(_ r: CGRect, radius: CGFloat, exponent n: CGFloat = 4) -> CGPath {
    let p = CGMutablePath()
    // The superellipse corner needs a longer run than a circular arc to look the
    // same size, so the "radius" is stretched (Apple uses roughly 1.5x).
    let k = min(radius * 1.52, min(r.width, r.height) / 2)
    let steps = 48
    func corner(cx: CGFloat, cy: CGFloat, sx: CGFloat, sy: CGFloat, from a0: CGFloat, to a1: CGFloat) {
        for i in 0...steps {
            let t = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
            let c = cos(t), s = sin(t)
            let x = cx + sx * k * pow(abs(c), 2 / n) * (c < 0 ? -1 : 1)
            let y = cy + sy * k * pow(abs(s), 2 / n) * (s < 0 ? -1 : 1)
            if p.isEmpty { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
    }
    let h = CGFloat.pi / 2
    // top-left origin, y grows downward
    corner(cx: r.minX + k, cy: r.minY + k, sx: 1, sy: 1, from: .pi, to: .pi + h)        // top-left
    corner(cx: r.maxX - k, cy: r.minY + k, sx: 1, sy: 1, from: .pi + h, to: 2 * .pi)    // top-right
    corner(cx: r.maxX - k, cy: r.maxY - k, sx: 1, sy: 1, from: 0, to: h)                // bottom-right
    corner(cx: r.minX + k, cy: r.maxY - k, sx: 1, sy: 1, from: h, to: .pi)              // bottom-left
    p.closeSubpath()
    return p
}

// MARK: - Geometry (1024 grid)

let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tileRadius: CGFloat = 824 * 0.225 // ~185: nominal radius; continuousRect stretches the curve run

/// The island: a black shape hanging from the tile's top edge with small
/// concave "ears" where it meets the edge, flaring from a notch-width neck into
/// a wider rounded panel — the notch "growing" into the clipboard panel.
func islandPath(neckHalf: CGFloat, panelHalf: CGFloat, neckDepth: CGFloat,
                flare: CGFloat, bottom: CGFloat, radius: CGFloat, ear: CGFloat) -> CGPath {
    let cx = grid / 2
    let top = tile.minY
    let p = CGMutablePath()
    let nl = cx - neckHalf, nr = cx + neckHalf
    let pl = cx - panelHalf, pr = cx + panelHalf
    let flareEnd = top + neckDepth + flare
    let k: CGFloat = 0.62 // corner handle length factor (slightly squarer than a circle)

    p.move(to: CGPoint(x: nl - ear, y: top - 40))             // start above the tile (clipped away)
    p.addLine(to: CGPoint(x: nl - ear, y: top))
    p.addQuadCurve(to: CGPoint(x: nl, y: top + ear), control: CGPoint(x: nl, y: top)) // left ear
    p.addLine(to: CGPoint(x: nl, y: top + neckDepth))
    // S-curve flare out to the panel width
    p.addCurve(to: CGPoint(x: pl, y: flareEnd),
               control1: CGPoint(x: nl, y: top + neckDepth + flare * 0.55),
               control2: CGPoint(x: pl, y: top + neckDepth + flare * 0.45))
    p.addLine(to: CGPoint(x: pl, y: bottom - radius))
    p.addCurve(to: CGPoint(x: pl + radius, y: bottom),
               control1: CGPoint(x: pl, y: bottom - radius * (1 - k)),
               control2: CGPoint(x: pl + radius * (1 - k), y: bottom))
    p.addLine(to: CGPoint(x: pr - radius, y: bottom))
    p.addCurve(to: CGPoint(x: pr, y: bottom - radius),
               control1: CGPoint(x: pr - radius * (1 - k), y: bottom),
               control2: CGPoint(x: pr, y: bottom - radius * (1 - k)))
    p.addLine(to: CGPoint(x: pr, y: flareEnd))
    p.addCurve(to: CGPoint(x: nr, y: top + neckDepth),
               control1: CGPoint(x: pr, y: top + neckDepth + flare * 0.45),
               control2: CGPoint(x: nr, y: top + neckDepth + flare * 0.55))
    p.addLine(to: CGPoint(x: nr, y: top + ear))
    p.addQuadCurve(to: CGPoint(x: nr + ear, y: top), control: CGPoint(x: nr, y: top)) // right ear
    p.addLine(to: CGPoint(x: nr + ear, y: top - 40))
    p.closeSubpath()
    return p
}

// MARK: - Drawing

enum Detail { case tiny, small, full }

func drawIcon(_ ctx: CGContext, pixels: Int) {
    let px = CGFloat(pixels)
    let s = px / grid
    let detail: Detail = pixels <= 16 ? .tiny : (pixels <= 64 ? .small : .full)
    /// one device pixel expressed in grid units
    let onePx = 1 / s

    // Flip to a top-left origin on the 1024 grid.
    ctx.translateBy(x: 0, y: px)
    ctx.scaleBy(x: s, y: -s)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let tilePath = continuousRect(tile, radius: tileRadius)

    // 1. Drop shadow (macOS grid: soft, slightly offset downward).
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * s), blur: 28 * s, color: rgb(0x000000, 0.45))
    ctx.addPath(tilePath)
    ctx.setFillColor(rgb(0x000000))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Tile background: deep graphite to black.
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    ctx.drawLinearGradient(gradient([(rgb(0x1c1c1e), 0), (rgb(0x0b0b0c), 0.62), (rgb(0x000000), 1)]),
                           start: CGPoint(x: 0, y: tile.minY), end: CGPoint(x: 0, y: tile.maxY), options: [])

    // Island geometry varies by detail so small sizes stay legible.
    let island: CGPath
    let islandBottom: CGFloat
    // The neck sits on the flat part of the tile's top edge (the continuous
    // corners use up ~283 units each side), then flares into the panel.
    switch detail {
    case .full:
        islandBottom = 632
        island = islandPath(neckHalf: 104, panelHalf: 274, neckDepth: 54, flare: 112,
                            bottom: islandBottom, radius: 126, ear: 26)
    case .small:
        islandBottom = 656
        island = islandPath(neckHalf: 118, panelHalf: 296, neckDepth: 40, flare: 96,
                            bottom: islandBottom, radius: 128, ear: 30)
    case .tiny:
        islandBottom = 676
        island = islandPath(neckHalf: 130, panelHalf: 310, neckDepth: 24, flare: 84,
                            bottom: islandBottom, radius: 128, ear: 22)
    }

    // 3. Soft cool-white glow under the island.
    if detail != .tiny {
        ctx.saveGState()
        let c = CGPoint(x: grid / 2, y: islandBottom - 10)
        ctx.translateBy(x: c.x, y: c.y)
        ctx.scaleBy(x: 1.7, y: 0.8)
        ctx.drawRadialGradient(gradient([(rgb(0xd6e6ff, detail == .full ? 0.20 : 0.16), 0),
                                         (rgb(0xb8d0ff, 0.06), 0.55),
                                         (rgb(0xb8d0ff, 0), 1)]),
                               startCenter: .zero, startRadius: 0,
                               endCenter: .zero, endRadius: 230, options: [])
        ctx.restoreGState()
    }

    // 4. The island itself: pure black, a hair darker than the tile.
    ctx.saveGState()
    ctx.addPath(island)
    ctx.setFillColor(rgb(0x000000))
    ctx.fillPath()
    ctx.restoreGState()

    // Hairline rim on the island so it separates from the dark tile.
    ctx.saveGState()
    ctx.addPath(island)
    ctx.clip()
    ctx.addPath(island)
    ctx.setLineWidth(max(3, 2 * onePx) * (detail == .full ? 1 : 1.4))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(gradient([(white(0), 0), (white(0.06), 0.3), (white(detail == .full ? 0.22 : 0.34), 1)]),
                           start: CGPoint(x: 0, y: tile.minY), end: CGPoint(x: 0, y: islandBottom), options: [])
    ctx.restoreGState()

    // A tiny camera lens in the island's neck: the cue that this is the notch.
    if detail == .full {
        let lens = CGRect(x: grid / 2 - 12, y: tile.minY + 20, width: 24, height: 24)
        ctx.addEllipse(in: lens)
        ctx.setFillColor(rgb(0x0d0f16))
        ctx.fillPath()
        ctx.addEllipse(in: lens.insetBy(dx: 7, dy: 7))
        ctx.setFillColor(rgb(0x1b2236))
        ctx.fillPath()
        ctx.addEllipse(in: CGRect(x: lens.midX - 7, y: lens.midY - 7, width: 5, height: 5))
        ctx.setFillColor(rgb(0x6f86b8, 0.55))
        ctx.fillPath()
    }

    // 5. Clipboard history stack inside the island.
    ctx.saveGState()
    ctx.addPath(island)
    ctx.clip()
    let cx = grid / 2
    struct Card { var rect: CGRect; var alpha: CGFloat; var radius: CGFloat }
    var cards: [Card] = []
    switch detail {
    case .full:
        let w: CGFloat = 384, h: CGFloat = 168, frontTop: CGFloat = 392
        cards = [
            Card(rect: CGRect(x: cx - (w - 96) / 2, y: frontTop - 76, width: w - 96, height: h), alpha: 0.25, radius: 34),
            Card(rect: CGRect(x: cx - (w - 48) / 2, y: frontTop - 38, width: w - 48, height: h), alpha: 0.55, radius: 36),
            Card(rect: CGRect(x: cx - w / 2, y: frontTop, width: w, height: h), alpha: 1.0, radius: 38),
        ]
    case .small:
        let w: CGFloat = 440, h: CGFloat = 200, frontTop: CGFloat = 410
        cards = [
            Card(rect: CGRect(x: cx - (w - 110) / 2, y: frontTop - 64, width: w - 110, height: h), alpha: 0.40, radius: 40),
            Card(rect: CGRect(x: cx - w / 2, y: frontTop, width: w, height: h), alpha: 0.95, radius: 44),
        ]
    case .tiny:
        let w: CGFloat = 460, h: CGFloat = 220, frontTop: CGFloat = 410
        cards = [
            Card(rect: CGRect(x: cx - (w - 130) / 2, y: frontTop - 78, width: w - 130, height: h), alpha: 0.45, radius: 44),
            Card(rect: CGRect(x: cx - w / 2, y: frontTop, width: w, height: h), alpha: 1.0, radius: 48),
        ]
    }
    for (i, card) in cards.enumerated() {
        let isFront = i == cards.count - 1
        ctx.saveGState()
        if isFront && detail == .full {
            // gentle lift so the front card floats above the others
            ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 30 * s, color: rgb(0x000000, 0.6))
        }
        ctx.addPath(continuousRect(card.rect, radius: card.radius / 1.52))
        if isFront && detail == .full {
            ctx.clip()
            ctx.drawLinearGradient(gradient([(white(card.alpha), 0), (rgb(0xe4e6eb, card.alpha), 1)]),
                                   start: CGPoint(x: 0, y: card.rect.minY), end: CGPoint(x: 0, y: card.rect.maxY), options: [])
        } else {
            // solid grey equal to white-at-alpha over black, so back cards never show through
            ctx.setFillColor(CGColor(srgbRed: card.alpha, green: card.alpha, blue: card.alpha * 1.02, alpha: 1))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    // Two short "text" lines on the front card (large sizes only).
    if detail == .full, let front = cards.last {
        let lx = front.rect.minX + 52
        let lineH: CGFloat = 22
        let lines: [(CGFloat, CGFloat, CGFloat)] = [ // (y offset, width, alpha)
            (front.rect.minY + 58, 214, 0.55),
            (front.rect.minY + 100, 140, 0.32),
        ]
        for (y, w, a) in lines {
            ctx.addPath(CGPath(roundedRect: CGRect(x: lx, y: y, width: w, height: lineH),
                               cornerWidth: lineH / 2, cornerHeight: lineH / 2, transform: nil))
            ctx.setFillColor(rgb(0x2c2c2e, a))
            ctx.fillPath()
        }
    }
    ctx.restoreGState()

    // 6. Faint inner highlight along the tile's top edge.
    ctx.addPath(tilePath)
    ctx.setLineWidth(max(3, 2 * onePx))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(gradient([(white(0.20), 0), (white(0.04), 0.18), (white(0.0), 0.5), (white(0.03), 1)]),
                           start: CGPoint(x: 0, y: tile.minY), end: CGPoint(x: 0, y: tile.maxY), options: [])
    ctx.restoreGState()
}

func renderPNG(pixels: Int, to url: URL) throws {
    guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                              space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "no context"])
    }
    ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    drawIcon(ctx, pixels: pixels)
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "make-icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "cannot encode \(url.path)"])
    }
    let dpi = 72.0 * Double(pixels) / Double(pixels) // keep 72 dpi; iconutil keys off filenames
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "make-icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "write failed \(url.path)"])
    }
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: swift make-icon.swift <output-dir>\n".data(using: .utf8)!)
    exit(64)
}
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
let iconset = outDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let fm = FileManager.default
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try renderPNG(pixels: base * scale, to: iconset.appendingPathComponent(name))
        print("wrote \(name) (\(base * scale) px)")
    }
}

let icns = outDir.appendingPathComponent("AppIcon.icns")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    FileHandle.standardError.write("iconutil failed (\(proc.terminationStatus))\n".data(using: .utf8)!)
    exit(1)
}
print("wrote \(icns.path)")
