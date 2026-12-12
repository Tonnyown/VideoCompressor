import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 12) {
            dropZone
            optionsBar
            qualityBar
            outputBar
            itemList
            actionBar
            logView
        }
        .padding()
        .frame(minWidth: 960, minHeight: 800)
    }

    // MARK: 拖放區

    private var dropZone: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(dropping ? Color.accentColor : Color.secondary,
                          style: StrokeStyle(lineWidth: 2, dash: [8]))
            .frame(height: 90)
            .overlay(Text("把 MP4 / MOV 拖到這裡（可複選）").foregroundStyle(.secondary))
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        Task { @MainActor in model.add(urls: [url]) }
                    }
                }
                return true
            }
    }

    // MARK: 參數列

    private var optionsBar: some View {
        HStack(spacing: 16) {
            Picker("編碼", selection: $model.codec) {
                ForEach(Codec.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)

            Picker("尺寸", selection: $model.maxSize) {
                ForEach(MaxSize.allCases) { Text($0.rawValue).tag($0) }
            }
            .frame(width: 200)

            Picker("FPS", selection: $model.fps) {
                ForEach(FPSOption.allCases) { Text($0.rawValue).tag($0) }
            }
            .frame(width: 160)

            Stepper("最低節省 \(model.minSave)%", value: $model.minSave, in: 0...90, step: 5)
                .frame(width: 180)
        }
        .disabled(model.busy)
    }

    // MARK: 畫質列（置中）

    private var qualityBar: some View {
        HStack(spacing: 12) {
            Spacer()
            Text("畫質")
            Slider(
                value: Binding(
                    get: { Double(model.quality) },
                    set: { model.quality = Int($0.rounded()) }
                ),
                in: 1...100,
                step: 1
            )
            .frame(width: 260)
            Text("\(model.quality)")
                .monospacedDigit()
                .frame(width: 32, alignment: .trailing)
            Text(model.codec == .av1
                 ? "越高越好（AV1 對映 CRF \(Int((51 - Double(model.quality) * 0.4).rounded()))）"
                 : "越高越好、檔案越大")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .disabled(model.busy)
    }

    // MARK: 輸出目錄

    private var outputBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
            Text(model.outDir.path)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            Spacer()
            Button("在 Finder 開啟") {
                NSWorkspace.shared.open(model.outDir)
            }
            .disabled(!FileManager.default.fileExists(atPath: model.outDir.path))
            Button("選擇輸出目錄") { model.chooseOutDir() }
                .disabled(model.busy)
        }
    }

    // MARK: 待處理列表

    private var itemList: some View {
        Group {
            if model.items.isEmpty {
                VStack {
                    Spacer()
                    Text("尚無檔案，請把影片拖到上方區域")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                List {
                    ForEach(model.items) { item in
                        VideoRow(item: item, model: model)
                    }
                }
                .frame(minHeight: 260)
            }
        }
    }

    // MARK: 操作按鈕
    private var actionBar: some View {
        HStack {
            Button("清除") { model.clear() }
                .disabled(model.busy || model.items.isEmpty)
            Spacer()
            if model.busy || model.paused {
                if model.paused {
                    Button("繼續") { model.resumeQueue() }
                } else {
                    Button("停止") { model.pauseQueue() }
                    Button("跳過") { model.skipCurrent() }
                }
            }
            Button("1. 預估壓縮比") { model.analyze() }
                .disabled(model.items.isEmpty)
            Button("2. 確認開始壓縮") { model.confirmAndStart() }
                .buttonStyle(.borderedProminent)
                .disabled(model.items.isEmpty)
        }
    }
    

    // MARK: Log

    private var logView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Log").font(.headline)
                Spacer()
                Button("在 Finder 顯示 Log") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.logURL])
                }
                .font(.caption)
            }
            ScrollView {
                Text(model.logs.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 170)
            .background(Color.black.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

// MARK: - 單一列
// MARK: - 單一列

struct VideoRow: View {
    @ObservedObject var item: VideoItem
    let model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            selectionControls

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1)
                Text(item.specText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let o = item.outputText {
                    Text(o)
                        .font(.caption)
                        .foregroundStyle(item.isOversized ? .orange : .green)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            Text(item.estimateText)
                .font(.caption)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 120, alignment: .trailing)

            Text(item.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .leading)
                .lineLimit(1)

            VStack(alignment: .trailing, spacing: 2) {
                ProgressView(value: item.progress)
                    .frame(width: 160)
                HStack(spacing: 8) {
                    Text(item.progressPercent).monospacedDigit()
                    Text(item.countdownText).monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .frame(width: 170, alignment: .trailing)

            if item.outURL != nil {
                Button {
                    model.openOutput(item)
                } label: {
                    Image(systemName: "play.rectangle")
                }
                .buttonStyle(.borderless)
                .help("直接開啟輸出檔")
            }

            if item.isOversized {
                Button(role: .destructive) {
                    model.deleteOutput(item)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("刪除過大的輸出檔（移到垃圾桶）")
            }
        }
        .padding(.vertical, 2)
    }

    // 主勾選與「強制」勾選，只在這裡定義一次
    @ViewBuilder
    private var selectionControls: some View {
        HStack(spacing: 6) {
            Toggle("", isOn: $item.selected)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(item.belowThreshold && !item.force)

            if item.belowThreshold {
                Toggle("強制", isOn: forceBinding)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("預估節省不足，勾選後仍會壓縮")
            }
        }
    }

    private var forceBinding: Binding<Bool> {
        Binding(
            get: { item.force },
            set: { newValue in
                item.force = newValue
                item.selected = newValue
            }
        )
    }
}
