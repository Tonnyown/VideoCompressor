//
//  Models.swift
//  VideoCompressor
//
//  Created by tonny112 on 2026/12/11.
//

import Foundation

// MARK: - 編碼器

enum Codec: String, CaseIterable, Identifiable {
    case h265 = "H.265"
    case h264 = "H.264"
    case av1  = "AV1"
    var id: String { rawValue }

    /// ffmpeg 編碼器（對應 -c:v）
    var encoder: String {
        switch self {
        case .h265: return "hevc_videotoolbox"
        case .h264: return "h264_videotoolbox"
        case .av1:  return "libsvtav1"          // Apple 硬體不支援 AV1 編碼，走軟體
        }
    }

    /// 畫質 1...100（越高越好）
    /// VideoToolbox 直接使用 -q:v；AV1 將 1...100 對映到 CRF 51...11（CRF 越低越好）
    func qualityArgs(_ q: Int) -> [String] {
        switch self {
        case .h265, .h264:
            return ["-q:v", "\(q)"]
        case .av1:
            let crf = Int((51 - Double(q) * 0.4).rounded())
            return ["-crf", "\(crf)", "-preset", "8"]
        }
    }

    /// ffprobe 回報的 codec_name，用於判斷「已是此編碼」
    var ffprobeName: String {
        switch self {
        case .h265: return "hevc"
        case .h264: return "h264"
        case .av1:  return "av1"
        }
    }

    /// HEVC 在 mp4 中需要 hvc1 tag 才能在 Apple 裝置播放
    var extraOutputArgs: [String] {
        self == .h265 ? ["-tag:v", "hvc1"] : []
    }
}

// MARK: - 尺寸

enum MaxSize: String, CaseIterable, Identifiable {
    case original = "原尺寸"
    case p1440    = "2560×1440"
    case p1080    = "1920×1080"
    case p720     = "1280×720"
    var id: String { rawValue }

    /// 等比縮入的邊界框；原尺寸用極大值，等同不縮放
    var box: (w: Int, h: Int) {
        switch self {
        case .original: return (99999, 99999)
        case .p1440:    return (2560, 1440)
        case .p1080:    return (1920, 1080)
        case .p720:     return (1280, 720)
        }
    }
}

// MARK: - FPS

enum FPSOption: String, CaseIterable, Identifiable {
    case original = "原始"
    case f60 = "60"
    case f30 = "30"
    case f24 = "24"
    var id: String { rawValue }

    var value: Int? {
        switch self {
        case .original: return nil
        case .f60: return 60
        case .f30: return 30
        case .f24: return 24
        }
    }
}

// MARK: - 編碼選項

struct EncodeOptions {
    let codec: Codec
    let maxSize: MaxSize
    let fps: FPSOption
    let quality: Int        // 1...100
    let minSave: Int        // 最低節省百分比，例如 10
}

// MARK: - 結果與錯誤

enum Outcome {
    case ok(inSize: Int64, outSize: Int64)
    case skipped
    case failed
}

enum AppError: LocalizedError {
    case msg(String)
    var errorDescription: String? {
        if case .msg(let s) = self { return s }
        return nil
    }
}

// MARK: - 格式化

func fmtSize(_ bytes: Int64) -> String {
    let d = Double(bytes)
    if d >= 1_073_741_824 { return String(format: "%.2f GB", d / 1_073_741_824) }
    if d >= 1_048_576     { return String(format: "%.1f MB", d / 1_048_576) }
    return String(format: "%.1f KB", d / 1024)
}

func fmtDuration(_ sec: Double) -> String {
    let s = Int(sec.rounded())
    let h = s / 3600, m = (s % 3600) / 60, r = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, r)
                 : String(format: "%02d:%02d", m, r)
}
