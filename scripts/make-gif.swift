// make-gif.swift
//
// Turns a folder of PNG frames into a looping GIF that stays small and smooth:
// one palette for the whole clip, a fixed dither pattern so gradients don't band or
// shimmer, and only the pixels that changed stored for each frame.
// Written from scratch; uses ImageIO only to read the PNGs.
//
//   swiftc -O scripts/make-gif.swift -o /tmp/make-gif
//   /tmp/make-gif <frames-dir> <out.gif> [fps=30] [tolerance=3] [firstFrame=0] [lastFrame=end]

import CoreGraphics
import Foundation
import ImageIO

func fail(_ message: String) -> Never { FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1) }

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { fail("usage: make-gif <frames-dir> <out.gif> [fps] [tolerance] [firstFrame] [lastFrame]") }
let fps = args.count > 2 ? Double(args[2]) ?? 30 : 30
let tolerance = args.count > 3 ? Int(args[3]) ?? 3 : 3
var files = ((try? FileManager.default.contentsOfDirectory(atPath: args[0])) ?? [])
    .filter { $0.hasPrefix("frame-") && $0.hasSuffix(".png") }.sorted().map { args[0] + "/" + $0 }
if args.count > 4 { files = Array(files[(Int(args[4]) ?? 0)...min(files.count - 1, args.count > 5 ? Int(args[5]) ?? .max : .max)]) }
guard !files.isEmpty else { fail("no frames") }

struct Picture { let width: Int, height: Int; var rgba: [UInt8] }

func load(_ path: String) -> Picture {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("cannot read \(path)") }
    var picture = Picture(width: image.width, height: image.height, rgba: [UInt8](repeating: 255, count: image.width * image.height * 4))
    picture.rgba.withUnsafeMutableBytes { bytes in
        let ctx = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return picture
}

// MARK: Palette: median cut over a sample of frames, then refined by averaging.

typealias Color = SIMD3<Float>

func makePalette(_ count: Int) -> [Color] {
    var histogram = [Int: Float]()
    for file in stride(from: 0, to: files.count, by: max(1, files.count / 40)).map({ files[$0] }) {
        let p = load(file)
        for i in stride(from: 0, to: p.rgba.count, by: 12) {
            let r = Int(p.rgba[i] >> 2), g = Int(p.rgba[i + 1] >> 2), b = Int(p.rgba[i + 2] >> 2)
            histogram[r << 12 | g << 6 | b, default: 0] += 1
        }
    }
    // Square root: common colours matter more, but small details still get a place.
    var points = histogram.map { key, n in
        (Color(Float(key >> 12 & 63), Float(key >> 6 & 63), Float(key & 63)) * 255 / 63, n.squareRoot())
    }
    points.sort { ($0.0.x, $0.0.y, $0.0.z) < ($1.0.x, $1.0.y, $1.0.z) }
    var boxes = [points]
    func spread(_ box: [(Color, Float)]) -> (axis: Int, score: Float) {
        var total: Float = 0, mean = Color(), square = Color()
        for (c, w) in box { total += w; mean += c * w; square += c * c * w }
        let variance = square - mean * mean / total
        let axis = variance.x > variance.y ? (variance.x > variance.z ? 0 : 2) : (variance.y > variance.z ? 1 : 2)
        return (axis, box.count < 2 ? 0 : variance[axis])
    }
    var spreads = [spread(points)]
    while boxes.count < count, let i = spreads.indices.max(by: { spreads[$0].score < spreads[$1].score }), spreads[i].score > 0 {
        let axis = spreads[i].axis
        let box = boxes[i].sorted { $0.0[axis] < $1.0[axis] }
        let half = box.reduce(0) { $0 + $1.1 } / 2
        var sum: Float = 0, cut = 1
        for (n, p) in box.enumerated() { sum += p.1; if sum >= half { cut = min(max(n, 1), box.count - 1); break } }
        boxes[i] = Array(box[..<cut]); boxes.append(Array(box[cut...]))
        spreads[i] = spread(boxes[i]); spreads.append(spread(boxes[boxes.count - 1]))
    }
    var palette = boxes.map { box in box.reduce(Color()) { $0 + $1.0 * $1.1 } / box.reduce(0) { $0 + $1.1 } }
    for _ in 0..<8 {
        var sums = [Color](repeating: Color(), count: palette.count), weights = [Float](repeating: 0, count: palette.count)
        for (c, w) in points {
            let k = nearest(c, palette)
            sums[k] += c * w; weights[k] += w
        }
        for k in palette.indices where weights[k] > 0 { palette[k] = sums[k] / weights[k] }
    }
    palette[nearest(Color(), palette)] = Color() // the island must be truly black
    return palette.map { $0.rounded(.toNearestOrEven) }
}

func nearest(_ c: Color, _ palette: [Color]) -> Int {
    var best = 0, distance = Float.infinity
    for (i, p) in palette.enumerated() {
        let d = c - p, e = (d * d * Color(0.9, 1.3, 0.8)).sum()
        if e < distance { distance = e; best = i }
    }
    return best
}

let palette = makePalette(255)
let clear: UInt8 = 255
struct Shared<T>: @unchecked Sendable { let p: UnsafeMutablePointer<T> }
let table = Shared(p: UnsafeMutablePointer<UInt8>.allocate(capacity: 1 << 18))
DispatchQueue.concurrentPerform(iterations: 64) { r in
    for g in 0..<64 { for b in 0..<64 {
        table.p[r << 12 | g << 6 | b] = UInt8(nearest(Color(Float(r), Float(g), Float(b)) * 255 / 63, palette))
    } }
}

/// 8×8 ordered dither, centred on zero.
let pattern: [Float] = (0..<64).map { i in
    var x = i % 8, y = i / 8, v = 0
    x ^= y
    for bit in 0..<3 { v |= ((x >> bit & 1) << 1 | (y >> bit & 1)) << (2 * (2 - bit)) }
    return (Float(v) + 0.5) / 64 - 0.5
}

// MARK: GIF writing

var out = Data()
func word(_ v: Int) { out.append(UInt8(v & 255)); out.append(UInt8(v >> 8 & 255)) }

/// LZW as GIF defines it: codes grow from 9 to 12 bits, packed low bit first, in blocks of up to 255 bytes.
func compress(_ pixels: [UInt8]) -> Data {
    var bytes = [UInt8](), bits: UInt32 = 0, held = 0
    bytes.reserveCapacity(pixels.count / 4)
    var next = [Int16](repeating: -1, count: 4096 * 256)
    var used = [Int](), size = 9, free = 258
    func put(_ code: Int) {
        bits |= UInt32(code) << UInt32(held); held += size
        while held >= 8 { bytes.append(UInt8(bits & 255)); bits >>= 8; held -= 8 }
    }
    put(256)
    var prefix = Int(pixels[0])
    for pixel in pixels.dropFirst() {
        let slot = prefix << 8 | Int(pixel)
        if next[slot] >= 0 { prefix = Int(next[slot]); continue }
        put(prefix)
        if free < 4096 {
            next[slot] = Int16(free); used.append(slot)
            if free == 1 << size { size += 1 }
            free += 1
        } else {
            put(256)
            for s in used { next[s] = -1 }
            used.removeAll(keepingCapacity: true); size = 9; free = 258
        }
        prefix = Int(pixel)
    }
    put(prefix); put(257)
    if held > 0 { bytes.append(UInt8(bits & 255)) }
    var data = Data([8])
    for start in stride(from: 0, to: bytes.count, by: 255) {
        let end = min(start + 255, bytes.count)
        data.append(UInt8(end - start)); data.append(contentsOf: bytes[start..<end])
    }
    data.append(0)
    return data
}

var shown: [UInt8] = [] // the colours each pixel was last encoded from
var before: [UInt8] = [] // the previous frame
var still: [UInt8] = [] // how many frames each pixel has been unchanged
var width = 0, height = 0, clock = 0
for (n, file) in files.enumerated() {
    autoreleasepool {
        let p = load(file)
        if n == 0 {
            width = p.width; height = p.height
            shown = p.rgba
            still = [UInt8](repeating: 0, count: width * height)
            out.append(contentsOf: "GIF89a".utf8); word(width); word(height)
            out.append(contentsOf: [0xF7, 0, 0])
            for c in palette { out.append(contentsOf: [UInt8(c.x), UInt8(c.y), UInt8(c.z)]) }
            out.append(contentsOf: [0, 0, 0])
            out.append(contentsOf: [0x21, 0xFF, 11]); out.append(contentsOf: "NETSCAPE2.0".utf8); out.append(contentsOf: [3, 1, 0, 0, 0])
        }
        var left = width, right = -1, top = height, bottom = -1
        var indexes = [UInt8](repeating: clear, count: width * height)
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 4
            if n > 0 {
                // A pixel that has come to rest, or is nearly black, must match closely, so nothing leaves a trace.
                let same = p.rgba[i] == before[i] && p.rgba[i + 1] == before[i + 1] && p.rgba[i + 2] == before[i + 2]
                still[y * width + x] = same ? min(still[y * width + x], 250) + 1 : 0
                let resting = still[y * width + x] >= 6
                let dark = max(p.rgba[i], p.rgba[i + 1], p.rgba[i + 2]) < 24
                let allowed = resting ? min(1, tolerance) : (dark ? min(2, tolerance) : tolerance)
                if abs(Int(p.rgba[i]) - Int(shown[i])) <= allowed, abs(Int(p.rgba[i + 1]) - Int(shown[i + 1])) <= allowed,
                   abs(Int(p.rgba[i + 2]) - Int(shown[i + 2])) <= allowed { continue }
            }
            for k in 0..<3 { shown[i + k] = p.rgba[i + k] }
            let c = Color(Float(p.rgba[i]), Float(p.rgba[i + 1]), Float(p.rgba[i + 2]))
            func index(_ c: Color) -> Int {
                let q = (c.clamped(lowerBound: Color(), upperBound: Color(repeating: 255)) * 63 / 255).rounded(.toNearestOrEven)
                return Int(table.p[Int(q.x) << 12 | Int(q.y) << 6 | Int(q.z)])
            }
            // Dither only as strongly as the palette misses this colour, so flat areas stay clean.
            let miss = c - palette[index(c)]
            let reach = min(14, 2.6 * (miss * miss).sum().squareRoot())
            indexes[y * width + x] = UInt8(index(c + reach * pattern[y % 8 * 8 + x % 8]))
            left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
        } }
        if right < 0 { left = 0; right = 0; top = 0; bottom = 0 }
        // Hundredths of a second, from true times, so rounding never adds up.
        let end = Int((Double(n + 1) / fps * 100).rounded())
        out.append(contentsOf: [0x21, 0xF9, 4, 0x05]); word(end - clock); out.append(clear); out.append(0)
        clock = end
        out.append(0x2C); word(left); word(top); word(right - left + 1); word(bottom - top + 1); out.append(0)
        var part = [UInt8](); part.reserveCapacity((right - left + 1) * (bottom - top + 1))
        for y in top...bottom { part.append(contentsOf: indexes[(y * width + left)...(y * width + right)]) }
        out.append(compress(part))
        before = p.rgba
    }
}
out.append(0x3B)
do { try out.write(to: URL(fileURLWithPath: args[1])) } catch { fail("\(error)") }
print(String(format: "%@: %dx%d, %d frames, %.2f s, %.2f MB", args[1], width, height, files.count, Double(clock) / 100, Double(out.count) / 1_048_576))
