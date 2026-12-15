import Foundation
import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import Speech
struct VideoSegment: Identifiable, Equatable {
    let id = UUID()
    var start: Double
    var end: Double
}
enum VideoProcessingTools {
    static func firstFrame(of url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 400)
        if let cg = try? await gen.image(at: .zero).image {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        return nil
    }
    static func filmstrip(of url: URL, count: Int = 14) async -> [NSImage] {
        let asset = AVURLAsset(url: url)
        let dur = await duration(of: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 160, height: 100)
        var frames: [NSImage] = []
        let n = max(4, count)
        for i in 0..<n {
            let t = CMTime(seconds: (dur * Double(i)) / Double(n), preferredTimescale: 600)
            if let cg = try? await gen.image(at: t).image {
                frames.append(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
            }
        }
        return frames
    }
    static func audioWaveforms(of url: URL, samples: Int = 260) async -> [[Float]] {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        var outputs: [AVAssetReaderTrackOutput] = []
        for track in tracks {
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            if reader.canAdd(out) { reader.add(out); outputs.append(out) }
        }
        guard !outputs.isEmpty, reader.startReading() else { return [] }
        var allTracks: [[Float]] = []
        for out in outputs {
            var trackPeaks: [Float] = []
            while let sbuf = out.copyNextSampleBuffer(), let bbuf = CMSampleBufferGetDataBuffer(sbuf) {
                var len = 0; var ptr: UnsafeMutablePointer<Int8>?
                CMBlockBufferGetDataPointer(bbuf, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
                if let ptr, len >= 2 {
                    let count = len / 2
                    let i16 = UnsafeRawPointer(ptr).bindMemory(to: Int16.self, capacity: count)
                    var maxVal: Int32 = 0
                    let step = max(1, count / 16)
                    var i = 0
                    while i < count {
                        let v = abs(Int32(i16[i]))
                        if v > maxVal { maxVal = v }
                        i += step
                    }
                    trackPeaks.append(Float(maxVal) / 32768.0)
                }
            }
            guard !trackPeaks.isEmpty else { continue }
            let bucket = max(1, trackPeaks.count / max(1, samples))
            var sampled: [Float] = []
            for i in stride(from: 0, to: trackPeaks.count, by: bucket) {
                let slice = trackPeaks[i..<min(trackPeaks.count, i + bucket)]
                sampled.append(slice.max() ?? 0)
            }
            allTracks.append(Array(sampled.prefix(samples)))
        }
        return allTracks
    }

    static func duration(of url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        if let dur = try? await asset.load(.duration) { return max(0.1, CMTimeGetSeconds(dur)) }
        return 1.0
    }
    static func exportMP4(sourceURL: URL, segments: [VideoSegment], speed: Double, mutedTrackIndices: Set<Int>, suffix: String = "_edited") async -> URL? {
        let asset = AVURLAsset(url: sourceURL)
        guard let totalDur = try? await asset.load(.duration) else { return nil }
        let maxSec = CMTimeGetSeconds(totalDur)
        let valid = segments.filter { $0.end - $0.start > 0.05 }
        guard !valid.isEmpty else { return nil }
        let comp = AVMutableComposition()
        guard let vTracks = try? await asset.loadTracks(withMediaType: .video), let srcVideo = vTracks.first,
              let dstVideo = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        if let pref = try? await srcVideo.load(.preferredTransform) { dstVideo.preferredTransform = pref }
        // Копируем ВСЕ аудиодорожки (и системный звук, и микрофон)
        var audioPairs: [(src: AVAssetTrack, dst: AVMutableCompositionTrack)] = []
        if let aTracks = try? await asset.loadTracks(withMediaType: .audio) {
            for (idx, aTrack) in aTracks.enumerated() where !mutedTrackIndices.contains(idx) {
                if let dstTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    audioPairs.append((aTrack, dstTrack))
                }
            }
        }
        var cursor: CMTime = .zero
        for seg in valid {
            let s = max(0, min(seg.start, maxSec - 0.05))
            let e = max(s + 0.05, min(seg.end, maxSec))
            let range = CMTimeRange(start: CMTime(seconds: s, preferredTimescale: 600), end: CMTime(seconds: e, preferredTimescale: 600))
            try? dstVideo.insertTimeRange(range, of: srcVideo, at: cursor)
            for pair in audioPairs { try? pair.dst.insertTimeRange(range, of: pair.src, at: cursor) }
            cursor = CMTimeAdd(cursor, range.duration)
        }
        if abs(speed - 1.0) > 0.01 {
            let fullRange = CMTimeRange(start: .zero, duration: comp.duration)
            comp.scaleTimeRange(fullRange, toDuration: CMTimeMultiplyByFloat64(comp.duration, multiplier: 1.0 / speed))
        }
        let outURL = sourceURL.deletingLastPathComponent().appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent + suffix + ".mp4")
        try? FileManager.default.removeItem(at: outURL)
        guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { return nil }
        exporter.shouldOptimizeForNetworkUse = true
        if #available(macOS 15.0, *) {
            do { try await exporter.export(to: outURL, as: .mp4); return outURL } catch { return nil }
        } else {
            exporter.outputURL = outURL; exporter.outputFileType = .mp4
            await exporter.export()
            return exporter.status == .completed ? outURL : nil
        }
    }
    static func exportGIF(sourceURL: URL, startSec: Double, endSec: Double, fps: Double = 12) async -> URL? {
        let asset = AVURLAsset(url: sourceURL)
        let maxSec = await duration(of: sourceURL)
        let s = max(0, min(startSec, maxSec - 0.1)); let e = max(s + 0.1, min(endSec, maxSec))
        let span = e - s; let frameCount = max(2, min(240, Int(span * fps))); let step = span / Double(frameCount)
        let gen = AVAssetImageGenerator(asset: asset); gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(seconds: step * 0.4, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: step * 0.4, preferredTimescale: 600)
        gen.maximumSize = CGSize(width: 960, height: 600)
        let outURL = sourceURL.deletingLastPathComponent().appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent + ".gif")
        try? FileManager.default.removeItem(at: outURL)
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.gif.identifier as CFString, frameCount, nil) else { return nil }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / fps, kCGImagePropertyGIFUnclampedDelayTime: 1.0 / fps]] as CFDictionary
        for i in 0..<frameCount {
            if let cg = try? await gen.image(at: CMTime(seconds: s + Double(i) * step, preferredTimescale: 600)).image { CGImageDestinationAddImage(dest, cg, frameProps) }
        }
        return CGImageDestinationFinalize(dest) ? outURL : nil
    }
    static func generateSRT(sourceURL: URL, localeID: String? = nil) async -> Result<URL, NSError> {
        let asset = AVURLAsset(url: sourceURL)
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        if audioTracks.isEmpty { return .failure(NSError(domain: "MacInfoSRT", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio track"])) }
        let auth = await withCheckedContinuation { cont in SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) } }
        guard auth == .authorized else { return .failure(NSError(domain: "MacInfoSRT", code: 2, userInfo: [NSLocalizedDescriptionKey: "Speech permission denied"])) }
        let recognizer = (localeID != nil && !localeID!.isEmpty) ? SFSpeechRecognizer(locale: Locale(identifier: localeID!)) : SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else { return .failure(NSError(domain: "MacInfoSRT", code: 3, userInfo: [NSLocalizedDescriptionKey: "Speech recognizer unavailable"])) }
        let tempM4A = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        var recURL = sourceURL
        if let exp = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
            if #available(macOS 15.0, *) { if (try? await exp.export(to: tempM4A, as: .m4a)) != nil { recURL = tempM4A } }
            else { exp.outputURL = tempM4A; exp.outputFileType = .m4a; await exp.export(); if exp.status == .completed { recURL = tempM4A } }
        }
        defer { try? FileManager.default.removeItem(at: tempM4A) }
        let req = SFSpeechURLRecognitionRequest(url: recURL); req.shouldReportPartialResults = false
        let result: SFSpeechRecognitionResult? = await withCheckedContinuation { cont in
            var done = false
            recognizer.recognitionTask(with: req) { res, err in
                if done { return }
                if let res, res.isFinal { done = true; cont.resume(returning: res) }
                else if err != nil { done = true; cont.resume(returning: nil) }
            }
        }
        guard let best = result?.bestTranscription, !best.segments.isEmpty else { return .failure(NSError(domain: "MacInfoSRT", code: 4, userInfo: [NSLocalizedDescriptionKey: "No speech detected"])) }
        var srt = ""
        for (idx, seg) in best.segments.enumerated() {
            srt += "\(idx + 1)\n\(formatSRTTime(seg.timestamp)) --> \(formatSRTTime(seg.timestamp + max(0.4, seg.duration)))\n\(seg.substring)\n\n"
        }
        let outURL = sourceURL.deletingPathExtension().appendingPathExtension("srt")
        do { try srt.write(to: outURL, atomically: true, encoding: .utf8); return .success(outURL) } catch { return .failure(error as NSError) }
    }
    private static func formatSRTTime(_ sec: Double) -> String {
        let h = Int(sec) / 3600; let m = (Int(sec) % 3600) / 60; let s = Int(sec) % 60; let ms = Int((sec - floor(sec)) * 1000)
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }
}
