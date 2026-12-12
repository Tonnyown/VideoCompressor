import Foundation
import SwiftUI
import Combine
import AppKit

@MainActor
final class VideoItem: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let sizeBytes: Int64

    @Published var duration: Double = 0
    @Published var specText: String = ""
    @Published var estimate: Double?
    @Published var estSeconds: Double?
    @Published var skipReason: String?
    @Published var selected: Bool = true
    @Published var status: String = "待預估"
    @Published var progress: Double = 0
    @Published var remaining: Double?
    @Published var outURL: URL?
    @Published var outSize: Int64?
    @Published var isOversized: Bool = false   // 輸出比原檔大，保留檔案等待使用者決定
    
    @Published var belowThreshold: Bool = false   // 預估節省不足
    @Published var force: Bool = false            // 使用者強制轉檔
    
    @Published var analyzed: Bool = false    // 已完成分析（不論成功與否）
    @Published var queued: Bool = false      // 已排入佇列，等待壓縮
    @Published var finished: Bool = false    // 已處理完畢（完成、略過、失敗、輸出過大）

    init(url: URL) {
        self.url = url
        self.name = url.lastPathComponent
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        self.sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    var estimateText: String {
        guard let e = estimate else { return "--" }
        var s = String(format: "預估 %.1f%%", e)
        if let t = estSeconds { s += "\n約 \(fmtDuration(t))" }
        return s
    }

    var outputText: String? {
        guard let u = outURL, let s = outSize else { return nil }
        let prefix = isOversized ? "輸出過大 " : "輸出 "
        return "\(prefix)\(fmtSize(s))　\(u.path)"
    }

    var progressPercent: String {
        String(format: "%.1f%%", progress * 100)
    }

    var countdownText: String {
        if progress >= 1 { return "已完成" }
        guard progress > 0, let r = remaining else { return "計算中…" }
        return "剩餘 \(fmtDuration(r))"
    }

    func apply(_ info: ProbeInfo) {
        duration = info.duration
        if let v = info.video {
            let vbr = Double(v.bit_rate ?? "") ?? 0
            specText = "\(v.codec_name ?? "?") · \(v.width ?? 0)×\(v.height ?? 0) · "
                + String(format: "%.2f fps", info.fps) + " · "
                + String(format: "%.1f Mbps", vbr / 1_000_000) + " · "
                + fmtSize(sizeBytes)
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var items: [VideoItem] = []
    @Published var codec: Codec = .h265 { didSet { invalidate() } }
    @Published var maxSize: MaxSize = .p1440 { didSet { invalidate() } }
    @Published var fps: FPSOption = .original { didSet { invalidate() } }
    @Published var quality: Int = 65 { didSet { invalidate() } }
    @Published var minSave: Int = 10 { didSet { invalidate() } }

    @Published var outDir: URL {
        didSet { UserDefaults.standard.set(outDir.path, forKey: Self.outKey) }
    }

    
    @Published var sessionOpen = false   // 已按過「1. 預估」，之後拖入的檔案會自動分析
    @Published var confirmed = false     // 已按過「2. 確認開始」，分析完成後會自動排入
    @Published var busy = false          // 佇列執行中
    
    @Published var paused = false          // 已停止，不再取下一個檔案
    private var skipCurrented = false        // 跳過目前正在壓縮的檔案
    private var currentProcess: Process?   // 目前的 ffmpeg 程序（用於跳過時終止）
    
    private var pipelineRunning = false
    
    @Published var logs: [String] = []
    


    private static let outKey = "outDirPath"

    let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/VideoCompressor.log")

    init() {
        if let p = UserDefaults.standard.string(forKey: Self.outKey) {
            outDir = URL(fileURLWithPath: p)
        } else {
            outDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("output_mp4")
        }
    }

    private var currentOptions: EncodeOptions {
        EncodeOptions(codec: codec, maxSize: maxSize, fps: fps,
                      quality: quality, minSave: minSave)
    }

    private var tag: String {
        "[\(codec.rawValue.replacingOccurrences(of: ".", with: ""))]"
    }

    // MARK: 輸出目錄

    func chooseOutDir() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = outDir
        panel.prompt = "選擇"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        outDir = url
        log("輸出目錄設為：\(url.path)")
    }

    // MARK: 檔案管理

    func add(urls: [URL]) {
        let exts = ["mp4", "mov", "m4v", "mkv"]
        for url in urls where exts.contains(url.pathExtension.lowercased()) {
            guard !items.contains(where: { $0.url == url }) else { continue }
            items.append(VideoItem(url: url))
            log("加入：\(url.lastPathComponent)")
        }
        // 工作階段已開啟時，新檔案自動進入分析與排程
        if sessionOpen { kickPipeline() }
    }

    func clear() {
        guard !busy else { return }
        items.removeAll()
        sessionOpen = false
        confirmed = false
        paused = false
    }

    /// 參數變更：只重置尚未完成的項目，已完成的保留
    private func invalidate() {
        confirmed = false
        for item in items where !item.finished {
            item.analyzed = false
            item.queued = false
            item.estimate = nil
            item.estSeconds = nil
            item.skipReason = nil
            item.belowThreshold = false
            item.force = false
            item.status = "待預估"
        }
    }

    // MARK: 按鈕動作

    /// 1. 預估：開啟工作階段並分析所有未分析的檔案
    func analyze() {
        guard !items.isEmpty else { return }
        sessionOpen = true
        let opts = currentOptions
        log("開始預估｜\(codec.rawValue) / \(maxSize.rawValue) / FPS \(fps.rawValue) / 畫質 \(quality) / 最低節省 \(minSave)%")
        kickPipeline()
    }

    /// 2. 確認開始：勾選的已分析檔案排入佇列，之後新檔案分析完也會自動排入
    func confirmAndStart() {
        guard !items.isEmpty else { return }
        paused = false              // 確認開始時一律解除暫停
        sessionOpen = true
        confirmed = true
        for item in items where item.analyzed && !item.finished {
            queueIfEligible(item)
        }
        let n = items.filter { $0.queued }.count
        log("確認開始：佇列中 \(n) 個，之後拖入的檔案會自動分析並排入")
        kickPipeline()
    }

    
    /// 停止：目前檔案跑完後暫停，不再取下一個
    func pauseQueue() {
        guard busy, !paused else { return }
        paused = true
        log("已停止：目前檔案完成後暫停，佇列保留")
    }

    /// 繼續：解除暫停並重新啟動佇列
    func resumeQueue() {
        guard paused else { return }
        paused = false
        log("繼續佇列")
        kickPipeline()
    }

    /// 跳過目前檔案：終止 ffmpeg，標記略過，繼續下一個
    func skipCurrent() {
        guard busy else { return }
        skipCurrented = true
        currentProcess?.terminate()
        log("跳過目前檔案")
    }
    
    
    
    // MARK: 佇列核心

    private func kickPipeline() {
        // 已在執行中：既有迴圈會自動撈到新項目，不需另開 Task
        guard !pipelineRunning else { return }
        pipelineRunning = true
        busy = true
        Task { await runPipeline() }
    }

    
    private func runPipeline() async {
        let opts = currentOptions
        var handled = 0
        while true {
            // 暫停時不取下一個，但仍需先分析（分析不佔用壓縮流程）
            if sessionOpen, let item = items.first(where: { !$0.analyzed }) {
                await analyzeOne(item, opts)
                continue
            }
            if paused { break }

            if let item = items.first(where: { $0.queued && !$0.finished }) {
                item.queued = false
                if item.selected {
                    handled += 1
                    skipCurrented = false
                    _ = await encodeOne(item, opts)
                    skipCurrented = false
                }
                item.finished = true
                continue
            }
            break
        }
        pipelineRunning = false
        busy = false
        log(paused ? "佇列已暫停（本輪處理 \(handled) 個）" : "佇列已清空（本輪處理 \(handled) 個）")
    }
    
    

    private func analyzeOne(_ item: VideoItem, _ opts: EncodeOptions) async {
        item.status = "分析中…"
        defer { item.analyzed = true }

        do {
            let info = try await FFmpegService.probe(item.url)
            item.apply(info)

            if let reason = skipReason(for: info) {
                item.skipReason = reason
                item.selected = false
                item.status = reason
                log("略過預估：\(item.name)｜\(reason)")
                return
            }

            let est = try await FFmpegService.estimate(url: item.url, info: info, opts: opts)
            item.estimate = est?.ratio
            item.estSeconds = est?.seconds

            if let e = est?.ratio, e > 100 - Double(minSave) {
                item.belowThreshold = true
                item.skipReason = "預估節省不足 \(minSave)%"
                item.selected = false
                item.status = "節省不足，可強制"
            } else {
                item.belowThreshold = false
                item.skipReason = nil
                item.selected = true
                item.status = "待確認"
            }

            let ratioStr = String(format: "%.1f", est?.ratio ?? -1)
            log("預估：\(item.name) → \(ratioStr)%，預計壓縮時長 \(fmtDuration(est?.seconds ?? 0))")

            if confirmed { queueIfEligible(item) }
        } catch {
            item.status = "分析失敗"
            log("分析失敗：\(item.name)｜\(error.localizedDescription)")
        }
    }

    private func queueIfEligible(_ item: VideoItem) {
        guard item.selected, item.estimate != nil, !item.finished else { return }
        item.queued = true
        item.status = "排隊中"
        log("排入佇列：\(item.name)")
    }





    // MARK: 開啟與刪除輸出

    func openOutput(_ item: VideoItem) {
        guard let u = item.outURL else { return }
        if !NSWorkspace.shared.open(u) {
            log("無法開啟：\(u.path)")
        }
    }

    /// 刪除過大的輸出檔（移到垃圾桶），原檔保留不動
    func deleteOutput(_ item: VideoItem) {
        guard let u = item.outURL else { return }
        do {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            log("已刪除輸出：\(u.lastPathComponent)（移到垃圾桶）")
            item.outURL = nil
            item.outSize = nil
            item.isOversized = false
            item.progress = 0
            item.remaining = nil
            item.status = "已刪除輸出"
        } catch {
            log("刪除失敗：\(u.lastPathComponent)｜\(error.localizedDescription)")
        }
    }

    // MARK: 預估


    private func skipReason(for info: ProbeInfo) -> String? {
        guard let v = info.video else { return "無視訊軌" }
        let vbr = Double(v.bit_rate ?? "") ?? 0
        if v.codec_name == codec.ffprobeName, vbr > 0, vbr < 2_000_000,
           (v.width ?? 9999) <= 1920 {
            return "已是 \(codec.rawValue) 且碼率低、1080p 以下，重壓不划算"
        }
        return nil
    }

    // MARK: 壓縮


    private func encodeOne(_ item: VideoItem, _ opts: EncodeOptions) async -> Outcome {
        let base = item.url.deletingPathExtension().lastPathComponent
        let out = outDir.appendingPathComponent("\(base)\(tag).mp4")
        let tmp = outDir.appendingPathComponent("\(base)\(tag).part.mp4")

        if FileManager.default.fileExists(atPath: out.path) {
            item.status = "已存在"
            item.outURL = out
            let attrs = try? FileManager.default.attributesOfItem(atPath: out.path)
            item.outSize = (attrs?[.size] as? NSNumber)?.int64Value
            log("已存在，略過：\(item.name) → \(out.path)")
            return .skipped
        }

        item.status = "壓縮中"
        item.progress = 0
        item.remaining = item.estSeconds
        item.isOversized = false
        
        if item.force {
            log("強制轉檔：\(item.name)（預估節省不足）")
        }
        
        log("開始：\(item.name)（\(fmtSize(item.sizeBytes))）預計 \(fmtDuration(item.estSeconds ?? 0))")
        let started = Date()

        do {
            let (status, err) = try await FFmpegService.encode(
                input: item.url, output: tmp, opts: opts,
                durationUS: item.duration * 1_000_000,
                onStart: { p in Task { @MainActor in self.currentProcess = p } }
            ) { p in
                Task { @MainActor in
                    item.progress = p
                    let elapsed = Date().timeIntervalSince(started)
                    item.remaining = p > 0.01 ? elapsed * (1 - p) / p : item.estSeconds
                }
            }
            
            currentProcess = nil

            if skipCurrented {
                try? FileManager.default.removeItem(at: tmp)
                item.status = "已跳過"
                item.progress = 0
                item.remaining = nil
                log("已跳過：\(item.name)")
                return .skipped
            }
            

            guard status == 0, FileManager.default.fileExists(atPath: tmp.path) else {
                try? FileManager.default.removeItem(at: tmp)
                item.status = "失敗"
                item.remaining = nil
                log("失敗：\(item.name)｜\(err.trimmingCharacters(in: .whitespacesAndNewlines))")
                return .failed
            }

            let attrs = try FileManager.default.attributesOfItem(atPath: tmp.path)
            let outSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let inSize = item.sizeBytes
            let secs = Date().timeIntervalSince(started)

            if outSize < inSize {
                try FileManager.default.moveItem(at: tmp, to: out)
                item.outURL = out
                item.outSize = outSize

                let ratio = String(format: "%.1f", Double(outSize) / Double(inSize) * 100)
                item.status = "完成 \(ratio)%"
                item.progress = 1
                item.remaining = 0
                log("完成：\(item.name) \(fmtSize(inSize)) → \(fmtSize(outSize))（\(ratio)%）實際耗時 \(fmtDuration(secs))")
                log("輸出位置：\(out.path)")

                let renamed = item.url.deletingLastPathComponent()
                    .appendingPathComponent("[已轉檔] \(item.url.lastPathComponent)")
                do {
                    try FileManager.default.moveItem(at: item.url, to: renamed)
                    log("原檔已改名：\(renamed.lastPathComponent)")
                } catch {
                    log("警告：原檔改名失敗｜\(error.localizedDescription)")
                }
                return .ok(inSize: inSize, outSize: outSize)
            } else {
                // 輸出過大：保留輸出檔，不改名原檔，由使用者決定是否刪除
                try FileManager.default.moveItem(at: tmp, to: out)
                item.outURL = out
                item.outSize = outSize
                item.isOversized = true
                item.status = "輸出過大，可刪除"
                item.progress = 1
                item.remaining = 0
                log("輸出過大：\(item.name) 輸出 \(fmtSize(outSize)) ≥ 原檔 \(fmtSize(inSize))，已保留輸出檔，原檔未改名")
                log("輸出位置：\(out.path)")
                return .skipped
            }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            item.status = "失敗"
            item.remaining = nil
            log("失敗：\(item.name)｜\(error.localizedDescription)")
            return .failed
        }
    }

    // MARK: Log

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    func log(_ message: String) {
        let line = "\(Self.stampFormatter.string(from: Date()))  \(message)"
        logs.append(line)

        try? FileManager.default.createDirectory(
            at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}
