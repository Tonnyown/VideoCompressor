//
//  FFmpegService.swift
//  VideoCompressor
//
//  Created by tonny112 on 2026/12/11.
//

import Foundation

// MARK: - ffprobe 結果

struct Estimate {
    let ratio: Double     // 預估輸出比例（%）
    let seconds: Double   // 預計壓縮時長（秒）
}

struct ProbeInfo: Decodable {
    struct Stream: Decodable {
        let codec_type: String?
        let codec_name: String?
        let width: Int?
        let height: Int?
        let r_frame_rate: String?
        let bit_rate: String?
    }
    struct Format: Decodable {
        let duration: String?
        let size: String?
    }

    let streams: [Stream]
    let format: Format

    var video: Stream? { streams.first { $0.codec_type == "video" } }
    var duration: Double { Double(format.duration ?? "") ?? 0 }
    var size: Int64 { Int64(format.size ?? "") ?? 0 }

    var fps: Double {
        guard let r = video?.r_frame_rate else { return 0 }
        let p = r.split(separator: "/").compactMap { Double($0) }
        guard p.count == 2, p[1] > 0 else { return 0 }
        return p[0] / p[1]
    }
}

// MARK: - ffmpeg 呼叫

enum FFmpegService {
    static let ffmpegPath  = findTool("ffmpeg")
    static let ffprobePath = findTool("ffprobe")

    static func findTool(_ name: String) -> String {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let p = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return name
    }

    // 取得影片資訊
    static func probe(_ url: URL) async throws -> ProbeInfo {
        let (status, out, err) = try await run(ffprobePath, [
            "-v", "error", "-print_format", "json",
            "-show_format", "-show_streams", url.path
        ])
        guard status == 0 else { throw AppError.msg("ffprobe 失敗：\(err)") }
        return try JSONDecoder().decode(ProbeInfo.self, from: Data(out.utf8))
    }

    // 組出 ffmpeg 參數（參數全部集中在這裡）
    static func buildArgs(input: String, output: String, opts: EncodeOptions,
                          start: Double? = nil, limit: Double? = nil) -> [String] {
        var a = ["-nostdin", "-hide_banner", "-loglevel", "error",
                 "-progress", "pipe:1", "-y"]
        if let s = start { a += ["-ss", String(format: "%.2f", s)] }
        a += ["-i", input]
        if let t = limit { a += ["-t", String(format: "%.2f", t)] }

        a += ["-map", "0:v:0", "-map", "0:a?"]

        let (w, h) = opts.maxSize.box
        a += ["-vf", "scale='min(iw,\(w))':'min(ih,\(h))':force_original_aspect_ratio=decrease:force_divisible_by=2"]

        if let f = opts.fps.value { a += ["-r", "\(f)"] }

        a += ["-c:v", opts.codec.encoder] + opts.codec.qualityArgs(opts.quality) + opts.codec.extraOutputArgs
        a += ["-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-f", "mp4", output]
        return a
    }

    // 實際壓縮，onProgress 回傳 0...1
    static func encode(input: URL, output: URL, opts: EncodeOptions,
                       start: Double? = nil, limit: Double? = nil,
                       durationUS: Double = 0,
                       onStart: @escaping @Sendable (Process) -> Void = { _ in },
                       onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> (Int32, String) {
        let args = buildArgs(input: input.path, output: output.path, opts: opts,
                             start: start, limit: limit)
        let (status, _, err) = try await run(ffmpegPath, args, onStart: onStart) { line in
            if durationUS > 0, line.hasPrefix("out_time_us="),
               let v = Double(line.dropFirst("out_time_us=".count)) {
                onProgress(min(max(v / durationUS, 0), 1))
            }
        }
        return (status, err)
    }

    // 預估壓縮比：取中段 30 秒試編，依長度外推（同腳本 estimate_ratio）
    static func estimate(url: URL, info: ProbeInfo, opts: EncodeOptions) async throws -> Estimate? {
        let dur = info.duration
        let inSize = info.size
        guard dur > 0, inSize > 0 else { return nil }

        let sampleLen = min(30, dur)
        let start = max(0, dur / 2 - sampleLen / 2)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sample_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let t0 = Date()
        let (status, err) = try await encode(input: url, output: tmp, opts: opts,
                                             start: start, limit: sampleLen)
        let elapsed = Date().timeIntervalSince(t0)
        guard status == 0 else { throw AppError.msg("試編失敗：\(err)") }

        let attrs = try FileManager.default.attributesOfItem(atPath: tmp.path)
        let sampleSize = (attrs[.size] as? NSNumber)?.doubleValue ?? 0

        let ratio = sampleSize / sampleLen * dur / Double(inSize) * 100
        // 以試編速度外推整部影片的壓縮時間
        let seconds = elapsed / sampleLen * dur
        return Estimate(ratio: ratio, seconds: seconds)
    }

    // 執行程序：逐行讀取 stdout，回傳 (狀態碼, stdout, stderr)
    static func run(_ exe: String, _ args: [String],
                    onStart: @escaping @Sendable (Process) -> Void = { _ in },
                    onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe()
        let err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        onStart(p)

        var stdout = ""
        for try await line in out.fileHandleForReading.bytes.lines {
            stdout += line + "\n"
            onLine(line)
        }
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, stdout, String(decoding: errData, as: UTF8.self))
    }
}
