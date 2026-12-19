// encode-video.swift
//
// Encodes a folder of PNG frames (frame-00000.png, frame-00001.png, ...) into
//   1) an H.264 MP4 (AVAssetWriter, Rec.709 tagged, High profile), and
//   2) a looping animated GIF (ImageIO), auto-shrunk to fit a size budget.
//
// Apple frameworks only. Frames are streamed one at a time, so memory stays low.
//
// Usage:
//   swift -suppress-warnings scripts/encode-video.swift <frames-dir> <out.mp4> <out.gif> [fps=60] [gifWidth=800] [gifFps=25] [gifMaxMB=8]
//   Give "-" for <out.gif> to skip the GIF (make-gif.swift makes a better one). MP4_MBITS=5 sets the MP4's bit rate.
//   swift scripts/encode-video.swift --verify <file.mp4> [file.gif]
//
// For long runs, compiling first is faster:
//   swiftc -O scripts/encode-video.swift -o /tmp/encode-video && /tmp/encode-video ...

import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Helpers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func fileSize(_ url: URL) -> Int64 {
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
}

func formatBytes(_ bytes: Int64) -> String {
    let mb = Double(bytes) / (1024 * 1024)
    return mb >= 1 ? String(format: "%.2f MB", mb) : String(format: "%.0f KB", Double(bytes) / 1024)
}

func loadImage(_ url: URL) -> CGImage {
    let opts = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let src = CGImageSourceCreateWithURL(url as CFURL, opts),
          let img = CGImageSourceCreateImageAtIndex(src, 0, opts)
    else { fail("cannot read image \(url.path)") }
    return img
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// MARK: - Verify mode

func verify(mp4Path: String, gifPath: String?) async {
    let url = URL(fileURLWithPath: mp4Path)
    let asset = AVURLAsset(url: url)
    do {
        let duration = try await asset.load(.duration)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            fail("no video track in \(mp4Path)")
        }
        let (size, fps, formats) = try await track.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
        var codec = "?"
        var colorInfo = ""
        if let fd = formats.first {
            let sub = CMFormatDescriptionGetMediaSubType(fd)
            let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((sub >> $0) & 0xFF))) }
            codec = String(chars)
            let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
            let prim = ext[kCVImageBufferColorPrimariesKey as String] as? String ?? "-"
            let xfer = ext[kCVImageBufferTransferFunctionKey as String] as? String ?? "-"
            let mat = ext[kCVImageBufferYCbCrMatrixKey as String] as? String ?? "-"
            colorInfo = "primaries=\(prim) transfer=\(xfer) matrix=\(mat)"
            // avcC byte 1 = profile_idc (66 Baseline, 77 Main, 100 High), byte 3 = level_idc.
            if let atoms = ext[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any],
               let avcC = atoms["avcC"] as? Data, avcC.count > 3 {
                let names: [UInt8: String] = [66: "Baseline", 77: "Main", 100: "High"]
                let p = avcC[avcC.startIndex + 1], l = avcC[avcC.startIndex + 3]
                codec += " (\(names[p] ?? "profile \(p)") profile, level \(Double(l) / 10))"
            }
        }
        let audio = try await asset.loadTracks(withMediaType: .audio).count

        // Count samples without decoding.
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(out)
        reader.startReading()
        var samples = 0
        while let sb = out.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sb) > 0 { samples += 1 }
        }

        print("MP4 \(mp4Path)")
        print(String(format: "  duration      %.3f s", duration.seconds))
        print("  track size    \(Int(size.width))x\(Int(size.height))")
        print(String(format: "  nominal fps   %.2f", fps))
        print("  codec         \(codec)")
        print("  color         \(colorInfo)")
        print("  video samples \(samples)")
        print("  audio tracks  \(audio)")
        print("  file size     \(formatBytes(fileSize(url)))")
    } catch {
        fail("verify failed: \(error)")
    }

    if let gifPath {
        let gurl = URL(fileURLWithPath: gifPath)
        guard let src = CGImageSourceCreateWithURL(gurl as CFURL, nil) else { fail("cannot open \(gifPath)") }
        let n = CGImageSourceGetCount(src)
        var total = 0.0
        for i in 0..<n {
            let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let g = p?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            total += (g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (g?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0
        }
        let p0 = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = p0?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = p0?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let props = CGImageSourceCopyProperties(src, nil) as? [CFString: Any]
        let loop = (props?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount]
        print("GIF \(gifPath)")
        print("  frames        \(n)")
        print("  size          \(w)x\(h)")
        print(String(format: "  duration      %.2f s", total))
        print("  loop count    \(loop.map { "\($0)" } ?? "none")")
        print("  file size     \(formatBytes(fileSize(gurl)))")
    }
}

// MARK: - MP4

func encodeMP4(frames: [URL], width: Int, height: Int, fps: Int, out: URL) async -> Int64 {
    try? FileManager.default.removeItem(at: out)
    let writer: AVAssetWriter
    do { writer = try AVAssetWriter(outputURL: out, fileType: .mp4) } catch { fail("AVAssetWriter: \(error)") }

    // ~12 Mbit/s at 1600x900@60, scaled by pixel count, mildly by fps.
    let pixels = Double(width * height)
    let fpsFactor = max(0.6, min(1.0, Double(fps) / 60.0))
    let chosen = ProcessInfo.processInfo.environment["MP4_MBITS"].flatMap(Double.init).map { $0 * 1_000_000 }
    let bitrate = Int(chosen ?? max(2_000_000, 12_000_000 * pixels / (1600 * 900) * fpsFactor))

    let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoMaxKeyFrameIntervalKey: fps * 2,
            AVVideoMaxKeyFrameIntervalDurationKey: 2.0,
            AVVideoAllowFrameReorderingKey: true,
        ],
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ])
    guard writer.canAdd(input) else { fail("cannot add video input") }
    writer.add(input)
    guard writer.startWriting() else { fail("startWriting: \(String(describing: writer.error))") }
    writer.startSession(atSourceTime: .zero)

    let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    let rect = CGRect(x: 0, y: 0, width: width, height: height)

    for (i, url) in frames.enumerated() {
        autoreleasepool {
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed { fail("writer failed: \(String(describing: writer.error))") }
                usleep(2_000)
            }
            guard let pool = adaptor.pixelBufferPool else { fail("no pixel buffer pool") }
            var pbOut: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut) == kCVReturnSuccess, let pb = pbOut else {
                fail("cannot create pixel buffer")
            }
            // Tag the source buffer as Rec.709 so no unexpected conversion happens.
            CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)

            CVPixelBufferLockBaseAddress(pb, [])
            guard let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: sRGB, bitmapInfo: bitmapInfo)
            else { fail("cannot create CGContext for pixel buffer") }
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(rect)
            ctx.interpolationQuality = .high
            ctx.draw(loadImage(url), in: rect)
            CVPixelBufferUnlockBaseAddress(pb, [])

            let t = CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))
            if !adaptor.append(pb, withPresentationTime: t) {
                fail("append frame \(i) failed: \(String(describing: writer.error))")
            }
        }
        if (i + 1) % 60 == 0 || i + 1 == frames.count {
            print("  mp4: \(i + 1)/\(frames.count) frames", terminator: "\r")
            fflush(stdout)
        }
    }
    print("")
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames.count), timescale: CMTimeScale(fps)))

    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { fail("finishWriting: \(String(describing: writer.error))") }
    return Int64(bitrate)
}

// MARK: - GIF

/// Writes a GIF and returns its byte size.
func encodeGIF(frames: [URL], srcW: Int, srcH: Int, fps: Int, gifWidth: Int, gifFps: Int, out: URL) -> (bytes: Int64, frames: Int, height: Int) {
    let w = min(gifWidth, srcW)
    let h = max(1, Int((Double(srcH) * Double(w) / Double(srcW)).rounded()))

    // Pick source frames at gifFps; derive per-frame delays in centiseconds from
    // the real timestamps so rounding error does not accumulate.
    var picks: [Int] = []
    let step = Double(fps) / Double(min(gifFps, fps))
    var k = 0.0
    while Int(k.rounded()) < frames.count {
        let idx = Int(k.rounded())
        if picks.last != idx { picks.append(idx) }
        k += step
    }
    let totalCS = Int((Double(frames.count) / Double(fps) * 100).rounded())

    let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(out.lastPathComponent).tmp")
    try? FileManager.default.removeItem(at: tmp)
    guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.gif.identifier as CFString, picks.count, nil) else {
        fail("cannot create GIF destination")
    }
    CGImageDestinationSetProperties(dest, [
        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
    ] as CFDictionary)

    let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    for (n, idx) in picks.enumerated() {
        autoreleasepool {
            let startCS = Int((Double(idx) / Double(fps) * 100).rounded())
            let endCS = n + 1 < picks.count ? Int((Double(picks[n + 1]) / Double(fps) * 100).rounded()) : totalCS
            let delay = Double(max(2, endCS - startCS)) / 100.0  // browsers clamp < 0.02 s

            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: sRGB, bitmapInfo: bitmapInfo) else { fail("cannot create GIF context") }
            ctx.interpolationQuality = .high
            ctx.draw(loadImage(frames[idx]), in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = ctx.makeImage() else { fail("cannot make GIF frame") }
            CGImageDestinationAddImage(dest, small, [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay,
                ],
            ] as CFDictionary)
        }
    }
    guard CGImageDestinationFinalize(dest) else { fail("GIF finalize failed") }
    try? FileManager.default.removeItem(at: out)
    do { try FileManager.default.moveItem(at: tmp, to: out) } catch { fail("move GIF: \(error)") }
    return (fileSize(out), picks.count, h)
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())

if args.first == "--verify" {
    guard args.count >= 2 else { fail("usage: --verify <file.mp4> [file.gif]") }
    await verify(mp4Path: args[1], gifPath: args.count >= 3 ? args[2] : nil)
    exit(0)
}

guard args.count >= 3 else {
    print("usage: swift scripts/encode-video.swift <frames-dir> <out.mp4> <out.gif> [fps=60] [gifWidth=800] [gifFps=25] [gifMaxMB=8]")
    print("       swift scripts/encode-video.swift --verify <file.mp4> [file.gif]")
    exit(2)
}

func intArg(_ i: Int, _ def: Int, _ name: String) -> Int {
    guard args.count > i else { return def }
    guard let v = Int(args[i]), v > 0 else { fail("\(name) must be a positive integer, got '\(args[i])'") }
    return v
}

let framesDir = URL(fileURLWithPath: args[0], isDirectory: true)
let mp4URL = URL(fileURLWithPath: args[1])
let gifURL = URL(fileURLWithPath: args[2])
let fps = intArg(3, 60, "fps")
let gifWidth = intArg(4, 800, "gifWidth")
let gifFps = intArg(5, 25, "gifFps")
let gifMaxMB = args.count > 6 ? (Double(args[6]) ?? -1) : 8.0
guard gifMaxMB > 0 else { fail("gifMaxMB must be a positive number") }

let names: [String]
do { names = try FileManager.default.contentsOfDirectory(atPath: framesDir.path) } catch { fail("cannot read \(framesDir.path): \(error)") }
let frames = names
    .filter { $0.hasPrefix("frame-") && $0.lowercased().hasSuffix(".png") }
    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    .map { framesDir.appendingPathComponent($0) }
guard !frames.isEmpty else { fail("no frame-*.png files in \(framesDir.path)") }

let first = loadImage(frames[0])
let width = first.width, height = first.height
if width % 2 != 0 || height % 2 != 0 {
    print("warning: \(width)x\(height) has an odd dimension; H.264 4:2:0 prefers even sizes")
}
for dir in [mp4URL, gifURL].map({ $0.deletingLastPathComponent() }) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
}

print("Encoding \(frames.count) frames (\(width)x\(height) @ \(fps) fps)")
let started = Date()
let bitrate = await encodeMP4(frames: frames, width: width, height: height, fps: fps, out: mp4URL)
let mp4Bytes = fileSize(mp4URL)
if args[2] == "-" {
    print("  mp4: \(width)x\(height), \(fps) fps, \(formatBytes(mp4Bytes))")
    exit(0)
}

// GIF attempts: requested settings, then lower fps, then smaller widths.
var attempts: [(w: Int, f: Int)] = [(gifWidth, gifFps)]
for f in [20, 15] where f < gifFps { attempts.append((gifWidth, f)) }
let lowFps = min(gifFps, 15)
for w in [720, 640, 560, 480] where w < gifWidth { attempts.append((w, lowFps)) }

let maxBytes = Int64(gifMaxMB * 1024 * 1024)
var gifResult: (bytes: Int64, frames: Int, height: Int) = (0, 0, 0)
var gifSettings = attempts[0]
for (n, a) in attempts.enumerated() {
    gifSettings = a
    gifResult = encodeGIF(frames: frames, srcW: width, srcH: height, fps: fps, gifWidth: a.w, gifFps: a.f, out: gifURL)
    let fits = gifResult.bytes <= maxBytes
    print("  gif: \(min(a.w, width))x\(gifResult.height) @ \(a.f) fps -> \(formatBytes(gifResult.bytes))\(fits ? "" : " (over \(gifMaxMB) MB)")")
    if fits { break }
    if n == attempts.count - 1 { print("warning: GIF still exceeds \(gifMaxMB) MB at the smallest setting; keeping it") }
}

let duration = Double(frames.count) / Double(fps)
print("")
print("Summary")
print("  frames     \(frames.count)")
print(String(format: "  duration   %.2f s", duration))
print("  mp4        \(mp4URL.path)")
print(String(format: "             %dx%d, %d fps, H.264 High, target %.1f Mbit/s, %@", width, height, fps, Double(bitrate) / 1e6, formatBytes(mp4Bytes)))
print("  gif        \(gifURL.path)")
print("             \(min(gifSettings.w, width))x\(gifResult.height), \(gifSettings.f) fps, \(gifResult.frames) frames, loops forever, \(formatBytes(gifResult.bytes))")
print(String(format: "  elapsed    %.1f s", Date().timeIntervalSince(started)))
