# VideoCompressor

macOS 批次影片壓縮工具（SwiftUI），支援 H.265、H.264、AV1 編碼。拖入多個影片後先預估壓縮比與時間，勾選後加入佇列自動依序壓縮，轉檔中仍可拖入新檔案。

## 功能

- 拖放多個 MP4 / MOV / M4V / MKV 檔案
- 編碼：H.265（VideoToolbox）、H.264（VideoToolbox）、AV1（SVT-AV1 軟體編碼）
- 最大尺寸等比縮入：原尺寸、2560×1440、1920×1080、1280×720
- FPS：原始、60、30、24
- 畫質滑桿 1–100（AV1 會對映為 CRF）
- 預估壓縮比與預計時長（取中段 30 秒試編後外推）
- 最低節省門檻，未達標的檔案可勾選「強制」後納入
- 單一佇列自動排程：轉檔中拖入的檔案會自動分析並排入，已完成項目不受影響
- 即時進度百分比與剩餘時間倒數
- 輸出後顯示大小與位置，可直接開啟；輸出過大時可刪除輸出檔
- 完整 log，寫入 `~/Library/Logs/VideoCompressor.log`，最新訊息顯示在上方
- 轉檔期間防止系統休眠
- 輸出目錄可自訂，設定保存在 UserDefaults

## 需求

- macOS 14 或以上
- Xcode 15 或以上
- Homebrew ffmpeg，需包含 VideoToolbox 與 libsvtav1

```bash
brew install ffmpeg svt-av1
```

## 建置與執行

1. 以 Xcode 開啟 `VideoCompressor.xcodeproj`。
2. 在 Signing & Capabilities 中移除 **App Sandbox**（App 需要直接執行 ffmpeg 並改名原檔）。
3. 按 ⌘R 執行。

## 使用方式

1. 把影片拖到上方區域。
2. 選擇編碼、尺寸、FPS、畫質與最低節省門檻。
3. 按 **1. 預估壓縮比**，之後拖入的檔案也會自動分析。
4. 勾選要壓縮的檔案，預估節省不足的檔案可勾選「強制」。
5. 按 **2. 確認開始壓縮**，勾選的檔案進入佇列，依序壓縮。

轉檔中可以繼續拖入檔案，新檔案會在分析完成後自動排入佇列。參數面板在執行中會停用，以免前後規格不一致。

輸出檔預設位於 `~/output_mp4`，檔名會加上編碼標籤，例如 `影片名[H265].mp4`。

壓縮完成後，原檔會改名為 `[已轉檔] 原檔名`。若輸出檔比原檔大，會保留輸出檔並顯示垃圾桶按鈕，由你決定是否刪除，原檔不會被改名。

## 專案結構
VideoCompressor/
├── VideoCompressorApp.swift # App 進入點
├── Models.swift # 編碼器、尺寸、FPS、格式化函式
├── FFmpegService.swift # ffprobe / ffmpeg 呼叫與預估
├── AppModel.swift # 狀態、佇列排程、壓縮流程、log
└── ContentView.swift # 介面


## 注意事項

- AV1 沒有 Apple 硬體編碼，速度較慢。
- 目前只輸出 MP4，只保留第一條影像與音訊，不保留字幕。
- 此 App 未經 Mac App Store 發佈流程，僅供自用。

## 授權

本專案僅供個人學習與使用。ffmpeg 依其自身授權條款發佈。