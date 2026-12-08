# ScriptTracker

<p align="center">
  <img src="Resources/AppIcon_1024.png" width="128" height="128" alt="ScriptTracker App Icon" />
</p>

**ScriptTracker** は、発表中の発話をリアルタイムに聞き取り、**「いま原稿のどこを読んでいるか」**を改行ズレゼロのトークン単位ハイライトと自動スクロールで追従表示する、ネイティブ macOS テレプロンプターアプリです。

外部パッケージ依存ゼロ（Pure Swift / SwiftUI / AppKit / AVFoundation / Speech）で構成されており、**Apple 純正音声認識** と **Cohere Transcribe 2.0 Nano (450M) / 2.0 (2B)** のハイブリッド ASR アーキテクチャ、**オフライン Pure-SwiftUI TeX 数式レンダリング**、**録音→全文文字起こし** を統合しています。

---

## 主な特徴

- **ハイブリッド ASR & 4段カスケード・フェイルオーバー**: Apple 純正（`SFSpeechRecognizer`）に加え、ローカル推論（`mlx-audio` による Cohere Transcribe 2.0 Nano）および Cohere v2 API に対応。裏での自動起動・既存サーバー相乗り・30秒サーキットブレーカー・本番無停止フォールバックを備えています。
- **改行ズレゼロの光学テレプロンプター**: 読み進めても文字幅・ウェイトが変わらない `WordFlowLayout` と 4 段階 Eye-Voice Span 輝度設計、画面共有に映らない最前面フローティング HUD（`NSWindow.sharingType = .none`）を搭載。
- **オフライン Pure-SwiftUI TeX 数式エンジン**: WebView / KaTeX / MathJax を一切使わず、Swift 製 AST パーサーで `$...$` / `$$...$$` / 分数 / 根号 / 行列 / 総和記号をネイティブ描画。
- **録音して全文文字起こし（`⌘⇧M`）**: マイク録音または音声ファイル（`.wav` / `.m4a` / `.mp3` / `.aiff`）をそのまま全文テキスト化し、ワンクリックで新規発表原稿へ取り込み可能。
- **Obsidian Dark Purple カスタム UI**: グラデーションや純正コントロール（`Picker` / `Slider` / `Toggle(.switch)`）を排し、放送機材風のフラットな高コントラスト UI（`StudioDesignSystem`）とカスタム波形オシロスコープを実装。

---

## 技術アーキテクチャ

### 1. マルチエンジン ASR と 4 段カスケード・フェイルオーバー

発表本番で絶対に追従が止まらないよう、`ASREngineCoordinator`・`CohereLocalServerManager`・`CohereTranscribeClient` の 3 層でローカル推論とフォールバックを制御しています。

```mermaid
flowchart TD
    A["音声入力 (AVAudioEngine)"] --> B["ASREngineCoordinator"]
    B -->|"Tier 1: 既存サーバー検出 (/v1/models)"| C["外部ローカルサーバーへ相乗り (ownedByApp=false)"]
    B -->|"Tier 2: Single-Flight 裏起動"| D["CohereLocalServerManager (mlx_audio.server)"]
    D -->|"連続3回失敗 / サーキットブレーカー開放 (30s)"| E{"allowCloudFallback?"}
    E -->|"ON + 認証トークンあり"| F["Tier 3: Cohere v2 API"]
    E -->|"OFF (デフォルト: プライバシー保護)"| G["Tier 4: Apple 純正 (SFSpeechRecognizer)"]
    C --> H["ScriptAligner"]
    D --> H
    F --> H
    G --> H
```

- **GUI `.app` 特有の `PATH` 欠落への対処（`CohereEnvironmentDetector`）**: Finder / Dock 起動時は `PATH` が `/usr/bin:/bin:/usr/sbin:/sbin` に制限されるため、`zsh -lc` のようなシェル経由起動（設定ファイルによる遅延・ハング原因）を避け、専用 venv → `~/.local/bin` → `/opt/homebrew/bin` → `/usr/local/bin` → `pyenv`/`conda` → `uvx` の順で `FileManager.isExecutableFile` による決定論的探索を実行します。
- **所有権分離と同期プロセス終了（`CohereLocalServerManager`）**:
  - 起動前に指定ポートへ `/v1/models`・`/health` を 0.6 秒プローブし、既存の OpenAI 互換サーバーが動いていれば **相乗りモード（`ownedByApp = false`）** として接続（アプリ終了時に誤って kill しない）。
  - 自前起動時は IPv4/IPv6 ループバックソケットで `port...port+10` の空きポートを自動選択し、`OSAllocatedUnfairLock` でプロセス参照を保護。`applicationWillTerminate` から同期的に `stopSynchronously()`（`SIGTERM` → 猶予後 `SIGKILL`）を呼ぶことで孤児プロセス残留を防ぎます。
  - `Pipe` の 64KB バッファ詰まりによるハングを防ぐため、`readabilityHandler` で非同期ドレインしつつ EOF で必ず `nil` クリアし、最新 120 行をリングバッファ保持します。
  - `NSWorkspace.didWakeNotification` を購読し、スリープ復帰時のソケット死活を再検証します。
- **本番無停止ランタイムフォールバック（`SpeechRecognitionService`）**:
  Cohere 推論が連続 3 回失敗した瞬間、マイクの `AVAudioEngine` と入力タップ（`requestBox`）を止めずにそのまま `SFSpeechAudioBufferRecognitionRequest` へ切り替え、音声を取りこぼさず Apple 純正へ引き継ぎます。
- **用途別 `URLSession` プロファイル分離（`CohereTranscribeClient`）**:
  - `.realtime`（4.5s / 7.5s）: `SlidingAudioWindowBuffer`（直近 3.2 秒リングバッファ・16kHz モノラル線形リサンプリング・簡易 VAD・メモリ内 PCM16 WAV 生成）で約 1.05 秒ごとに送信。
  - `.fullTranscription`（60s / 600s）: 最大 15 分の録音 WAV をタイムアウト切れなく一括文字起こし。
- **セキュリティ設計（`CohereSecurityValidator`）**:
  - `/bin/sh -c` を一切使わず `Process.executableURL` + `arguments` 配列で直接起動。
  - モデル ID の許可リスト／正規表現検証、ポート `1024...65535` クランプ、シンボリックリンク解決後の world-writable（`0o022`）バイナリ拒否。
  - `DYLD_INSERT_LIBRARIES` / `PYTHONPATH` 等を継承しない環境変数サニタイズ、`localhost` 宛てリクエストへの `Authorization` ヘッダー送信遮断、ログ内の `Bearer` トークン自動マスク（`[REDACTED]`）。

---

### 2. Swift 6 Concurrency 準拠のリアルタイム音声パイプライン

CoreAudio のリアルタイムスレッド（`AVAudioInputNode.installTap`）と Swift 6 の `@MainActor` 隔離チェックが衝突してクラッシュする問題を回避するため、以下の構造を採用しています。

- **`nonisolated static` ファクトリ隔離**: `installAudioTap` と `makeRecognitionTask` を `nonisolated static` として切り出し、`@MainActor` クラスのプロパティをリアルタイムスレッドのクロージャへ暗黙キャプチャしない設計。
- **ハードウェアネイティブフォーマット追従**: `installTap(format: nil)` を使用し、Bluetooth ヘッドセット接続やサンプルレート変更時に発生するフォーマット不一致クラッシュを防止。`.AVAudioEngineConfigurationChange` 通知で自動復旧します。
- **ロック保護ポーリング**: 音量レベルは `OSAllocatedUnfairLock` 保護の `AudioLevelBox` へ書き込み、UI 側から 30fps でポーリングすることで、オーディオスレッドから `DispatchQueue.main.async` を連打する負荷を排除。
- **60 秒制限回避ローテーション**: Apple Speech のセッション上限に当たる前（50 秒間隔）で透過的に認識タスクをローテーションします。

---

### 3. 誤ジャンプ防止付きリアルタイム原稿アライメント（`ScriptAligner` / `TextNormalizer`）

- **読み（ひらがな）正規化**: `CFStringTokenizer`（`kCFStringTokenizerAttributeLatinTranscription` + `CFStringTransform`）で日本語の漢字・カタカナをひらがな読みへ変換して比較するため、ASR の同音異義語・漢字変換揺れを吸収します。
- **順序保存ハイブリッドスコア**: 局所ウィンドウ（現在位置 `-14 ... +92` トークン）内で、順序保存 LCS + bigram Dice 係数 + 末尾オーバーラップを組み合わせたスコアリングを実施。
- **2-Hit 一意性ヒステリシス**: 話し手が章を飛ばした・戻った場合のグローバルジャンプは、1 回目の候補検出では飛ばず、2 連続ヒットかつ次点候補との有意差（一意性）を確認してから移動することで誤ジャンプを防ぎます。

---

### 4. オフライン Pure-SwiftUI TeX 数式レンダリング（`TeXMathParser` / `MathFormulaView`）

WebView の起動遅延・メモリ消費・オフライン制約を避けるため、Swift のみで TeX サブセットのレクサー／AST パーサー／SwiftUI レンダラーを実装しました。

- 対応構文: インライン数式（`$...$`, `\(...\)`）、ディスプレイ数式（`$$...$$`, `\[...\]`）、`\frac`、`\sqrt[n]{x}`、上付き・下付き添字、`\sum` / `\int` / `\lim` 等の大型演算子、アクセント記号、行列（`matrix` / `pmatrix` / `bmatrix`）、ギリシャ文字・黒板太字（`\mathbb{R}` 等）。
- 演出キュー（`[ゆっくり]` `[スライド切替]`）のパーサー（`ScriptCueParser`）と協調し、数式内の `[...]`（例: `\sqrt[3]{x}`）を誤ってキューとして消費しない保護機構を備えています。

---

## ディレクトリ構成

```text
Sources/ScriptTracker/
├── ScriptTrackerApp.swift              # エントリポイント・メニュー・終了時同期フック
├── Audio/
│   ├── ASREngineCoordinator.swift      # 4段カスケード解決・サーキットブレーカー・プリウォーム
│   ├── CohereLocalServerManager.swift  # Single-Flight自動起動・相乗り・同期停止・ログ収集
│   ├── CohereEnvironmentDetector.swift # macOS GUI向け決定論的バイナリ探索
│   ├── CohereSecurityValidator.swift   # モデルID/ポート/権限検証・環境サニタイズ・ログマスク
│   ├── CohereTranscribeClient.swift    # 用途別タイムアウト分離HTTPクライアント・WAVエンコーダ
│   ├── SpeechRecognitionService.swift  # リアルタイム追従・無停止フォールバック
│   ├── FullAudioTranscriptionService.swift # 録音→全文文字起こし（最大15分WAV）
│   └── AudioDeviceManager.swift        # CoreAudio 入力デバイス診断
├── Engine/
│   ├── ScriptAligner.swift             # 順序保存LCS + ヒステリシス原稿位置合わせ
│   ├── TextNormalizer.swift            # CFStringTokenizer 読み正規化
│   ├── ScriptParser.swift              # Markdown見出し・段落・文・トークン分解
│   ├── ScriptCueParser.swift           # 演出キュー抽出（数式保護付き）
│   └── TeXMathParser.swift             # オフライン TeX AST パーサー
├── DesignSystem/
│   ├── StudioDesignSystem.swift        # Obsidian Dark Purple トークン・カスタムコントロール
│   └── ElasticMotionSystem.swift       # スプリングモーション・トースト・シート遷移
├── State/
│   ├── ScriptTrackerViewModel.swift    # アプリ状態・タイマー・ペース計測
│   ├── AppSettings.swift               # UserDefaults 永続化設定
│   ├── ScriptLibraryStore.swift        # 原稿ライブラリ自動保存・外部ファイル連携
│   └── RehearsalHistoryStore.swift     # リハーサル履歴・セクション別時間記録
└── Views/
    ├── MainContentView.swift           # メインレイアウト・D&Dインポート
    ├── LibrarySidebarView.swift        # 統合コンソール・実稼働エンジンバッジ
    ├── TeleprompterView.swift          # 改行ズレゼロ光学プロンプター
    ├── FloatingPrompterController.swift# 画面共有非表示の最前面HUD (NSPanel)
    ├── VoiceRecorderTranscribeSheet.swift # 録音＆音声ファイル全文文字起こしシート
    ├── SettingsPopoverView.swift       # 表示・音声・Cohere環境診断ポップオーバー
    ├── MathFormulaView.swift           # Pure-SwiftUI TeX 数式ビュー
    └── ...
```

---

## ビルド・テスト・起動

macOS 14.0 以上（Apple Silicon 推奨 / Command Line Tools の `swift` のみでビルド可能、Xcode 本体不要）:

```bash
# 1. リリースビルド & .app バンドル生成 & アドホック署名
./scripts/build_app.sh

# 2. アプリを起動
open build/ScriptTracker.app
```

### テスト実行

```bash
# セキュリティ検証・タイムアウト分離・サーキットブレーカー・フォールバックテスト
swift scripts/test_cohere_resilience.swift

# SwiftPM テスト
swift test
```

### Cohere Transcribe 2.0 Nano ローカル推論を使う場合（任意）

Apple Silicon Mac に `mlx-audio` が入っていれば、設定パネルで **Cohere Local** を選ぶだけでアプリが裏で自動起動します（未導入・未起動時は自動的に Apple 純正へフォールバックします）。

```bash
# uv がある場合
uv tool install mlx-audio

# または pip の場合
pip3 install -U mlx-audio
```

---

## キーボードショートカット

| ショートカット | 動作 |
| --- | --- |
| `⌘ Return` | 音声追従 開始 / 一時停止 |
| `⌘ ⇧ M` | 録音して全文文字起こしシートを開く |
| `⌘ ⇧ D` | マイクなしデモ再生 開始 / 停止 |
| `⌘ ⇧ F` | 最前面フローティング HUD 表示切替（画面共有非表示） |
| `⌘ ⇧ Z` | Zen（集中）モード切替 |
| `⌘ ↑` / `⌘ ↓` | 前の文 / 次の文へ移動 |
| `⌘ R` / `⌘ ⇧ R` | 先頭へリセット / リハーサルを記録してリセット |
| `⌘ E` | 発表ステージ / 原稿エディタ切替 |
| `⌘ N` / `⌘ O` / `⌘ S` | 新規原稿 / ファイルを開く / 保存 |

---

## ライセンス

MIT License
