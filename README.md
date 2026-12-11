# VideoCompressor

macOS 批次影片壓縮工具（SwiftUI），支援 H.265、H.264、AV1 編碼，拖入多個影片後先預估壓縮比與時間，確認後再開始轉檔。

## 功能

- 拖放多個 MP4 / MOV / M4V / MKV 檔案
- 編碼選擇：H.265（VideoToolbox）、H.264（VideoToolbox）、AV1（SVT-AV1 軟體編碼）
- 最大尺寸等比縮入：原尺寸、2560×1440、1920×1080、1280×720
- FPS 調整：原始、60、30、24
- 畫質滑桿 1–100（AV1 會對映為 CRF）
- 預估壓縮比與預計時長（取中段 30 秒試編後外推）
- 最低節省門檻，未達標的檔案可手動勾選「強制」
- 即時進度百分比與剩餘時間倒數
- 輸出後顯示大小與位置，可直接開啟；輸出過大時可刪除輸出檔
- 完整 log 記錄，寫入 `~/Library/Logs/VideoCompressor.log`
- 轉檔期間防止系統休眠
- 輸出目錄可自訂，設定會保存在 UserDefaults

## 需求

- macOS 14 或以上
- Xcode 15 或以上
- Homebrew ffmpeg，需包含 VideoToolbox 與 libsvtav1 支援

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
3. 按 **1. 預估壓縮比**，等待每個檔案的預估結果。
4. 勾選要壓縮的檔案。預估節省不足的檔案預設不勾選，可勾選「強制」後納入。
5. 按 **2. 確認開始壓縮**。

輸出檔預設位於 `~/output_mp4`，檔名會加上編碼標籤，例如 `影片名[H265].mp4`。

壓縮完成後，原檔會改名為 `[已轉檔] 原檔名`。若輸出檔比原檔大，會保留輸出檔並顯示垃圾桶按鈕，由你決定是否刪除，原檔不會被改名。

## 專案結構

VideoCompressor/
├── VideoCompressorApp.swift # App 進入點
├── Models.swift # 編碼器、尺寸、FPS、格式化函式
├── FFmpegService.swift # ffprobe / ffmpeg 呼叫與預估
├── AppModel.swift # 狀態與壓縮流程、log
└── ContentView.swift # 介面


## 注意事項

- AV1 沒有 Apple 硬體編碼，速度較慢。
- 目前只輸出 MP4，只保留第一條影像與音訊，不保留字幕。
- 此 App 未經 Mac App Store 發佈流程，僅供自用。

## 授權

本專案僅供個人學習與使用。ffmpeg 依其自身授權條款發佈。