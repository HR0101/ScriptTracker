# ScriptTracker

<p align="center">
  <img src="Resources/AppIcon_1024.png" width="128" height="128" alt="ScriptTracker App Icon" />
</p>

> `macOS 14+` | `Pure Swift` | `Zero Dependencies` | `MIT License` | `20+ Edge-Case Tests`

**ScriptTracker** は、発表・登壇・オンライン面談中の発話をリアルタイムに聞き取り、**いま原稿のどこを読んでいるか**を改行ズレゼロのトークン単位ハイライトと自動スクロールで追従表示する、ネイティブ macOS テレプロンプター＆構造化メモ補助アプリです。

外部パッケージ依存ゼロ（Pure Swift / SwiftUI / AppKit / AVFoundation / Speech）で構成されており、**Apple 純正音声認識** と **Cohere Transcribe 2.0 Nano (450M) / 2.0 (2B)** のハイブリッド ASR アーキテクチャ、**Keyword Cue Mode（要点キューモード）**、**オフライン Pure-SwiftUI TeX 数式レンダリング**、**ディスクストリーミング長時間録音→全文文字起こし** を統合しています。

## Keyword Cue Mode & Presenter-Only Overlay

- **Keyword Cue Mode（要点キューモード・`⌘⇧K`）**: 全文棒読みではなく、STAR法（`[S]` `[T]` `[A]` `[R]`）・定量数値（`[#]`）・逆質問メモ（`[?]`）の要点3〜5個だけをカメラ直下（幅 360pt）のミニマル HUD に表示。発話した項目から位置固定のまま静かにチェックアウトされます。
- **Presenter-Only Overlay（全ウィンドウ画面共有非映り込み）**: `WindowPrivacyGuard` により、HUD だけでなくメインウィンドウ・シート・設定画面を含む全 `NSWindow` へ `sharingType = .none` と `isRestorable = false` を一元適用し、`CGWindowListCopyWindowInfo` で WindowServer 側の除外状態を実測検証します。
- **On-Device Forced & Ephemeral Session**: 厳格オンデバイスモードでは `requiresOnDeviceRecognition = true` を Fail-Closed で強制し、停止・一時停止・スリープ・終了時に音声リングバッファを `memset_s` でゼロ埋め破棄します。
- **Instant Manual Override**: 音声認識が詰まった瞬間でも、アクティブ時は `Space` / `↑↓←→` / `⌫`（Undo）、非アクティブ時は `⌥⌘Space / ↓ / → / ← / Q / H（パニックハイド）` で即座に手動介入でき、介入後 2.0 秒間はスナップバックを防止します。

> **Non-Goals（意図的に実装しないこと）**: ScriptTracker は発表者自身が準備した構成メモを補助するテレプロンプターです。LLM によるリアルタイム回答生成は行わず、外部クラウドへの音声送信もデフォルトで完全に遮断します（[SECURITY.md](SECURITY.md) / [Demo Recording Guide](docs/DEMO_RECORDING_GUIDE.md)）。

## Structured Markdown & Oral Defense Mode

`ScriptTracker` supports structured Markdown scripts, Q&A decks, and local reference pointers to act as a **100% on-device Oral Defense Companion** for academic presentations, thesis defenses, technical interviews, and lightning talks.

- **Structured Script Parsing**: Reads YAML `目安時間`, timed section headings (`### 導入（0:00-0:30）`), `## 時間調整用のメモ`, and `## 記号の一覧` to power real-time pacing hints and math/term pronunciation matching.
- **Deterministic Q&A & PDF Sync**: Indexes user-authored Q&A cards (`**S1** ★〔キーワード: ...〕`, `口頭で（約15秒）`, `見る所：5ページ 図2.1`, `関連：A2`) with `+1p/-1p` PDF page offset adjustment—zero cloud LLM generation or hallucination.
- **Safe & Private Live Operation**: Enforces Read-Only Ingestion, Read-Freeze snapshot locking during live sessions, external display/mirroring warnings, automatic backup/unlinked PDF exclusion, and screen-share-invisible HUD rendering.

For full formatting syntax and operational guidelines, see [docs/STRUCTURED_MARKDOWN_GUIDE.md](docs/STRUCTURED_MARKDOWN_GUIDE.md).

---

## 相性の良い原稿の書き方（Markdown ガイド）

ScriptTracker はプレーンな `.md` / `.txt` でもそのまま動きますが、以下のルールに沿って Markdown を書くと、**音声追従の精度・アウトライン移動・時間配分・数式表示** のすべてが最も安定して機能します。

### 1. 基本ルール（これだけ押さえれば OK）

| 書き方 | ScriptTracker 側の挙動 |
| :--- | :--- |
| `#` / `##` / `###` 見出し | 左サイドバーの **アウトライン** とセクション別推定時間の区切りになります。 |
| 1 文ごとに `。` または改行 | 文単位のハイライト・前後移動（`⌘⌥↑` / `⌘⌥↓`）の単位になります。全角ピリオド `．` を使う場合も **1 文 1 改行** にしておくと文分割が正確です。 |
| `[スライド切替]` `[ゆっくり]` `[一呼吸]` `[強調]` `[デモ開始]` `[笑顔]`（`【...】` も可・24 文字以内） | **演出キュー** として音声追従の照合から自動除外され、色付きバッジで表示されます。`[スライド切替]` は設定 ON 時にスライド自動送りのトリガーにもなります。 |
| `[表記\|よみ]`（例：`[RAG\|らぐ]`、`[LLM\|えるえるえむ]`） | **インライン読み仮名**。画面には `RAG` / `LLM` を表示しつつ、音声認識との照合は `らぐ` / `えるえるえむ` で行います。 |
| `$x(n)$` / `$$E = mc^2$$` | オフライン TeX レンダラでネイティブ描画されます。数式内の `\sqrt[3]{x}` などは演出キューとして誤爆しないよう保護されます。 |
| YAML フロントマター `目安時間: 5分` | インポート時に目標タイマーとタイトルを自動設定します（`target_minutes: 5`、`8分30秒`、`8:30` も対応）。 |

### 2. パターン別おすすめテンプレート

#### パターン A：LT・一般プレゼン向け（シンプル構成）

普段のプレゼンや 5 分 LT では、見出し・短い文・演出キューだけで十分です。

```markdown
---
title: 新しいアーキテクチャ移行の振り返り
目安時間: 5分
---

# 導入
[笑顔] こんにちは。本日は [RAG|らぐ] 検索基盤をローカル構成へ移行した知見を共有します。
[スライド切替] まず最初に、移行前の課題から整理します。

# 課題と解決策
[ゆっくり] 従来のクラウド構成では、平均レイテンシが 450 ミリ秒かかっていました。
そこで軽量モデルをローカル常駐させる構成に切り替えました。
[強調] 結果として応答時間を 65% 短縮し、オフライン環境でも安定動作するようになりました。

# デモとまとめ
[デモ開始] 実際の動作画面をお見せします。
[一呼吸] 以上で発表を終わります。ご清聴ありがとうございました。
```

#### パターン B：研究発表・ゼミ・口頭試問向け（構造化構成）

`## 原稿` セクションを設けると、**読み上げ本文だけを自動抽出**し、`## 時間調整用のメモ` と `## 記号の一覧` を補助バナー・発音辞書へ自動で振り分けます（元の外部ノートは Read-Only で保護されます）。

```markdown
---
title: 適応フィルタによるノイズ低減手法の比較
目安時間: 10分
---

## 原稿

### 導入（0:00-0:30）
本日は、非定常雑音環境における適応フィルタの収束速度と定常誤差のトレードオフについて報告します。
[スライド切替] はじめに背景と課題設定を整理します。

### 提案手法（0:30-5:30）
入力信号ベクトル $x(n)$ とフィルタ係数 $w(n)$ を用い、誤差信号 $e(n)$ の二乗平均を最小化します。
図2.1をご覧ください。ステップサイズ $\mu$ を信号電力で正規化することで、発散を防ぎつつ収束を高速化しています。

### 実験結果とまとめ（5:30-10:00）
[強調] 従来法に対して平均 3.2 dB の SNR 改善を確認しました。

## 時間調整用のメモ
- 巻きたい: 提案手法の導出ステップを省略し、更新式の直感的な意味のみ述べる。
- 余った: 計算量 $O(N)$ と実時間処理レイテンシの補足を追加する。
- 聞かれたら: 実験条件の細目と図 2.1 の比較結果を補足する。

## 記号の一覧
| 記号 | 読み方 | 意味 |
| :--- | :--- | :--- |
| $x(n)$ | えっくすえぬ | 入力信号ベクトル |
| $\mu$ | みゅー | ステップサイズ |
```

> **ポイント**: `### セクション名（0:00-0:30）` のように時刻を付けると動的ペース調整バナーが有効になり、`図2.1をご覧ください` のように書くと `[図2.1 / 一呼吸]` キューが自動補完されます。Q&A デッキ記法や PDF ページ補正の詳細は [docs/STRUCTURED_MARKDOWN_GUIDE.md](docs/STRUCTURED_MARKDOWN_GUIDE.md) を参照してください。

#### パターン C：オンライン面談・要点キューモード（`⌘⇧K`）向け

全文を読み上げず要点だけを表示したい場合は、STAR 法や数値タグで短く書きます。

```markdown
# 自己紹介・開発経験
- [S] 大学ゼミの発表支援ツールを個人開発
- [T] 本番中の視線ズレと誤ジャンプをゼロにする課題
- [A] Swift 単独でひらがな正規化と 2-Hit ヒステリシスを実装
- [#] 異常系テスト 20 件を全通過、応答遅延を 65% 削減
- [?] 開発チームのコードレビュー文化について伺いたい
```

### 3. 音声追従の精度を上げるコツ・避けたい書き方

- **実際に口に出す語順で書く**: 体言止めの箇条書きより話し言葉に近い文のほうが、ひらがな読み照合のスコアが安定します。
- **数式の前後に日本語の文を添える**: 数式単体（`$$...$$` のみの行）は音声照合対象外になるため、「次の式のように定義します」など前後に短い発話文を置くとスムーズに通過します。
- **読み上げない情報は本文に混ぜない**: 長いコードブロック、URL のベタ書き、大きな表、発表メモは `## 原稿` の外（`## 時間調整用のメモ` や別ファイルの Q&A デッキ）へ分離してください。
- **同一フレーズの連続を避ける**: 「次に進みます。」のような短い定型文だけを複数セクションで繰り返すより、「次に提案手法へ進みます。」のように固有語を 1 語混ぜると、章ジャンプ時の位置特定がより正確になります。

### 4. AI に原稿を作らせるプロンプト（コピペ用）

Gemini / ChatGPT / Claude などで ScriptTracker 向けの原稿を生成する場合は、以下のプロンプトをそのまま貼り付けて `[...]` の箇所だけ埋めてください。

#### 発表原稿生成プロンプト（LT・研究発表・ゼミ対応）

```text
Markdown（.md）形式の発表原稿を作成してください。

# 入力情報
- 発表テーマ・元資料: [ここにスライド内容・論文要旨・メモを貼り付け]
- 目標時間: [例: 5分 / 10分]
- 聞き手: [例: 研究室の教授・学生 / エンジニア向けLT / 社内レビュー]
- 原稿タイプ: [通常プレゼン / 研究発表（構造化モード）]

# 出力ルール（厳守）
1. 先頭に YAML フロントマターで `title` と `目安時間` を記述する。
2. 文字数は日本語で「1分あたり約300〜320文字」を目安に調整する。
3. 実際に口に出す自然な話し言葉で書き、1文を短め（30〜60文字程度）に区切り、必ず1文ごとに改行する。
4. 読み上げない指示は24文字以内の演出キューとして角括弧で記述する（使用可: `[スライド切替]` `[ゆっくり]` `[一呼吸]` `[強調]` `[デモ開始]` `[笑顔]`）。
5. 音声認識が誤変換しやすい専門用語・英字略語は、初出時または必要箇所にインライン読み仮名 `[表記|よみ]` を付ける（例: `[RAG|らぐ]`、`[LLM|えるえるえむ]`）。
6. 数式が必要な場合は `$...$` または `$$...$$` で記述し、数式だけの行の前後に短い日本語の説明文を添える。
7. 同じ短い定型文（「次に進みます。」など）を複数セクションで繰り返さず、セクション固有の語を1語以上含める。
8. 読み上げ本文の中に、コードブロック・URLのベタ書き・大きなMarkdown表を混ぜない。

# セクション構成
- 「通常プレゼン」の場合: `# 見出し` ごとに本文を記述する。
- 「研究発表（構造化モード）」の場合: 以下の3セクションで構成する。
  - `## 原稿`: 配下に時刻付きの `### セクション名（MM:SS-MM:SS）` を並べ、読み上げ本文のみを記述する。図を参照する箇所は「図○をご覧ください。」と書く。
  - `## 時間調整用のメモ`: `- 巻きたい:` `- 余った:` `- 聞かれたら:` の3項目を箇条書きする。
  - `## 記号の一覧`: 原稿内の数式記号・専門用語を `| 記号 | 読み方 | 意味 |` のMarkdown表でまとめる。

出力はそのまま `.md` ファイルとして保存できるよう、Markdown本文のみを返してください。
```

#### 想定Q&Aデッキ生成プロンプト（口頭試問・ゼミ質疑向け・任意）

```text
以下の発表原稿・資料をもとに、ScriptTracker の Q&A ドロワーでそのまま読み込める想定質問デッキ（Markdown形式）を8〜12件作成してください。

# 元資料
[ここに発表原稿や論文・スライドの要点を貼り付け]

# 出力フォーマット（厳守）
各質問は以下の形式を厳密に守ってください。
- 見出し行: `**S1** ★〔キーワード: 語句1, 語句2, 語句3, 読み仮名〕`（頻出・重要質問には `★` を付け、IDは `S1, S2...` や `A1, A2...` で連番にする）
- 質問行: `質問：...`
- 回答行: `- 口頭で（約15秒）：結論から先に1〜2文で簡潔に答える。`
- 参照行: `- 見る所：○ページ 図○`（不明な場合は `- 見る所：該当スライド`）
- 関連行: `- 関連：関連する別質問ID`（例: `S2`）

出力は `## 想定質問デッキ` から始まる Markdown 本文のみを返してください。
```

---

## 主な特徴

- **ハイブリッド ASR & 4段カスケード・フェイルオーバー**: Apple 純正（`SFSpeechRecognizer`）に加え、ローカル推論（`mlx-audio` による Cohere Transcribe 2.0 Nano）および Cohere v2 API に対応。裏での自動起動・既存サーバー相乗り・30秒サーキットブレーカー・本番無停止フォールバックを備えています。
- **改行ズレゼロの光学テレプロンプター**: 読み進めても文字幅・ウェイトが変わらない `WordFlowLayout` と 4 段階 Eye-Voice Span 輝度設計、画面共有に映らない最前面フローティング HUD（`NSWindow.sharingType = .none`）を搭載。
- **オフライン Pure-SwiftUI TeX 数式エンジン**: WebView / KaTeX / MathJax を一切使わず、Swift 製 AST パーサーで `$...$` / `$$...$$` / 分数 / 根号 / 行列 / 総和記号をネイティブ描画。
- **録音して全文文字起こし（`⌘⇧M`）**: マイク録音または音声ファイル（`.wav` / `.m4a` / `.mp3` / `.aiff`）をそのまま全文テキスト化し、ワンクリックで新規発表原稿へ取り込み可能。
- **Obsidian Dark Purple カスタム UI**: グラデーションや純正コントロール（`Picker` / `Slider` / `Toggle(.switch)`）を排し、放送機材風のフラットな高コントラスト UI（`StudioDesignSystem`）とカスタム波形オシロスコープを実装。

---

## 競合製品との違い・ScriptTracker ならではの強みと個性

一般的なテレプロンプター（定速スクロール型、Web/Electron 製の簡易プロンプター、クラウド音声認識のみに依存した製品）と比較したとき、**ScriptTracker** は **「技術・研究発表や LT の本番で、視線・テンポ・プライバシーを一切犠牲にせず完走するための専用計器」** として設計されています。

### 一般的なテレプロンプターとの比較

| 比較軸 | 一般的な定速／手動スクロール型 | Web / クラウド音声追従型 | **ScriptTracker** |
| :--- | :--- | :--- | :--- |
| **追従方式** | 固定速度スクロール / リモコン手動 | クラウド ASR 送信（遅延・オフライン不可） | **ローカル完結ハイブリッド ASR**（Apple 純正 + Cohere 2.0 Nano）＋ 無停止フォールバック |
| **日本語の漢字揺れ** | 対象外 | 文字列完全一致ベースで止まりやすい | **`CFStringTokenizer` によるひらがな読み正規化** ＋ 2-Hit ヒステリシスで誤ジャンプ防止 |
| **数式（TeX）対応** | プレーンテキストのみ | 非対応、または WebView/KaTeX 依存で重い | **オフライン Pure-SwiftUI TeX AST レンダラ**（`\frac`, `\sqrt`, 行列, `\sum` 等をネイティブ描画） |
| **ハイライト時の視認性** | 行全体や太字切替で改行がズレる | DOM 再レイアウトで文字が揺れる | **改行ズレゼロ (`WordFlowLayout`)** ＋ 先読み用 4 段階輝度カーブ |
| **Zoom / Meet 画面共有** | ウィンドウがそのまま映り込む | ブラウザタブ共有時に誤爆しやすい | **`NSWindow.sharingType = .none` の最前面 HUD** で画面共有・録画から完全隔離 |
| **ランタイム負荷・依存** | 軽量だが機能限定 | Electron / Node / 大量依存で高メモリ | **外部パッケージ依存ゼロ**・Command Line Tools (`swift`) のみで単体ビルド可能 |

### ScriptTracker 独自の 5 つの個性

1. **「技術・学術発表・LT」に特化した原稿体験**
   数式ブロック（`$$...$$`）やインライン TeX（`$E = mc^2$`）をそのまま原稿に書けるだけでなく、`[スライド切替]` `[ゆっくり]` `[強調]` `[デモ開始]` といった**演出キュー**を音声追従対象から自動除外してバッジ表示します。数式内の `[3]`（`\sqrt[3]{x}` 等）を誤ってキュー扱いしない保護機構まで備えています。
2. **「読む前の数単語」が見える Eye-Voice Span 設計**
   現在読んでいる単語だけを明滅させるのではなく、既読を暗く落とし、直近先読み（+8 トークン）を高輝度に保つ 4 段階の非線形輝度カーブを採用。さらにハイライト時も文字幅・ウェイトを一切変えないため、目が次に読む位置を見失いません。
3. **オフライン・プライバシー優先でも高精度を諦めない 4 段カスケード ASR**
   デフォルトで外部クラウドへ音声を送らず、Apple 純正オンデバイス認識と Apple Silicon ローカルの Cohere Transcribe 2.0 Nano（`mlx-audio`）を自動で使い分けます。万が一ローカル推論サーバーが落ちても、マイクの入力タップを止めずに Apple 純正へ**本番無停止でリアルタイム引き継ぎ**します。
4. **本番後の「振り返り」まで一気通貫（時間配分 × ペース計測 × 履歴）**
   エディタ側のセクション別推定時間テレメトリ、発表中のリアルタイムペース表示（余裕／遅れ秒数＋24 セグメント LED ゲージ）、終了時のリハーサル履歴保存、さらに**録音／音声ファイルからの全文文字起こし（`⌘⇧M`）**まで 1 つのアプリに統合しています。
5. **放送コンソール × 弾性モーションの触覚的な操作感**
   OS 標準コントロールを排した高コントラストな Obsidian Dark 盤面に、非対称スプリング・体積保存のスクイッシュ押下・リキッドメタボール展開・浮遊ゼリートースト（`ElasticMotionSystem`）を組み合わせ、リハーサルや操作そのものが心地よいツールに仕上げています。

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
├── ScriptTrackerApp.swift                   # エントリポイント・メニュー・終了時同期フック
├── Audio/
│   ├── ASREngineCoordinator.swift           # 4段カスケード解決・サーキットブレーカー・プリウォーム
│   ├── CohereLocalServerManager.swift       # Single-Flight自動起動・相乗り・同期停止・ログ収集
│   ├── CohereEnvironmentDetector.swift      # macOS GUI向け決定論的バイナリ探索
│   ├── CohereSecurityValidator.swift        # モデルID/ポート/権限検証・環境サニタイズ・ログマスク
│   ├── CohereTranscribeClient.swift         # 用途別タイムアウト分離HTTPクライアント・WAVエンコーダ
│   ├── SpeechRecognitionService.swift       # リアルタイム追従・無停止フォールバック
│   ├── FullAudioTranscriptionService.swift  # 録音→全文文字起こし（最大15分WAV）
│   └── AudioDeviceManager.swift             # CoreAudio 入力デバイス診断
├── Engine/
│   ├── ScriptAligner.swift                  # 順序保存LCS + ヒステリシス原稿位置合わせ
│   ├── TextNormalizer.swift                 # CFStringTokenizer 読み正規化
│   ├── ScriptParser.swift                   # Markdown見出し・段落・文・トークン分解
│   ├── ScriptCueParser.swift                # 演出キュー抽出（数式保護付き）
│   └── TeXMathParser.swift                  # オフライン TeX AST パーサー
├── DesignSystem/
│   ├── StudioDesignSystem.swift             # Obsidian Dark Purple トークン・カスタムコントロール
│   └── ElasticMotionSystem.swift            # スプリングモーション・トースト・シート遷移
├── State/
│   ├── ScriptTrackerViewModel.swift         # アプリ状態・タイマー・ペース計測
│   ├── AppSettings.swift                    # UserDefaults 永続化設定
│   ├── ScriptLibraryStore.swift             # 原稿ライブラリ自動保存・外部ファイル連携
│   └── RehearsalHistoryStore.swift          # リハーサル履歴・セクション別時間記録
└── Views/
    ├── MainContentView.swift                # メインレイアウト・D&Dインポート
    ├── LibrarySidebarView.swift             # 統合コンソール・実稼働エンジンバッジ
    ├── TeleprompterView.swift               # 改行ズレゼロ光学プロンプター
    ├── FloatingPrompterController.swift     # 画面共有非表示の最前面HUD (NSPanel)
    ├── VoiceRecorderTranscribeSheet.swift   # 録音＆音声ファイル全文文字起こしシート
    ├── SettingsPopoverView.swift            # 表示・音声・Cohere環境診断ポップオーバー
    ├── MathFormulaView.swift                # Pure-SwiftUI TeX 数式ビュー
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

### インストールと自動アップデート

Apple Silicon Mac では、配布用 DMG を開き、ScriptTracker を「アプリケーション」にドラッグしてください。自動更新機能の追加前の版をお使いの場合も、この手順で入れ替えられます。[GitHub Releases](https://github.com/HR0101/ScriptTracker/releases/latest)

アプリは起動時に最新版を確認し、更新があればダウンロードして SHA-256 とコード署名を検証します。「再起動して適用」で更新できます。設定で「終了時に準備済みの更新を適用」をオンにすると、通常終了時に更新され、次に開いたときから最新版を使えます。手動で確認する場合は、メニューの「ScriptTracker」→「アップデートを確認…」を選んでください。

ArkServer の `Sign ScriptTracker` ワークフローは、アプリと配布用 DMG を Developer ID で署名し、Apple の公証チケットを添付します。ScriptTracker の Release ワークフローは、署名・公証チケット・対象コミットを検証してから、インストール用 DMG と自動更新用 ZIP を公開します。[ArkServer の署名ワークフロー](https://github.com/HR0101/ArkServer/actions/workflows/scripttracker-sign.yml)

### インストーラーのプレビューを生成

`build/ScriptTracker.app` を生成したあと、以下を実行すると Finder の背景と配置を確認できる `build/ScriptTracker.dmg` ができます。配布用 DMG の署名と公証は GitHub Actions で行います。

```bash
python3 -m venv .build/dmg-tools
.build/dmg-tools/bin/pip install 'dmgbuild==1.6.7'
PATH="$PWD/.build/dmg-tools/bin:$PATH" ./scripts/build_dmg.sh
```

### テスト実行

モックテストハーネス（`VirtualClock` + `MockSpeechStreamHarness`）による言い直し・スキップ・同音異義語・ノイズ混入・数値境界・10,000文字超長文スクロール・手動クールダウンの **20件の異常系・境界値テスト** を収録しています。

```bash
# 発話追従・要点キュー 異常系20件テスト（Command Line Tools 単体で本番ソースを直接検証）
swift scripts/test_alignment_and_interview.swift

# セキュリティ検証・タイムアウト分離・サーキットブレーカー・フォールバックテスト
swift scripts/test_cohere_resilience.swift

# SwiftPM テスト（Xcode / GitHub Actions macOS CI）
swift test
```

### Start Reading Here（レビュアー向け主要ファイルガイド）

| 注目ポイント | ファイル | 設計上の見どころ |
| :--- | :--- | :--- |
| **発話追従アルゴリズム** | `Sources/ScriptTracker/Engine/ScriptAligner.swift` | ひらがな読み正規化 + 順序保存 LCS/Dice + 重複定型句タイブレーク + 手動クールダウン |
| **要点キューエンジン** | `Sources/ScriptTracker/Engine/InterviewCueEngine.swift` | STAR法・数値境界一致・同音異義語ガード・`partial → tentative → final` ヒステリシス |
| **全ウィンドウ画面共有保護** | `Sources/ScriptTracker/System/WindowPrivacyGuard.swift` | 全 `NSWindow` + `childWindows` への `sharingType = .none` 一元適用と WindowServer 実測検証 |
| **オンデバイス強制 & キャッシュ破棄** | `Sources/ScriptTracker/Audio/SpeechRecognitionService.swift` | Fail-Closed オンデバイス強制、`memset_s` ゼロ埋め破棄、Swift 6 Concurrency 準拠タップ隔離 |
| **モックテストハーネス (20件)** | `Tests/ScriptTrackerTests/ScriptAlignerEdgeCaseTests.swift` | `VirtualClock` と `partial/revision/final` ストリームによる決定論的異常系テスト |

*(デモGIF・動画の収録手順は [docs/DEMO_RECORDING_GUIDE.md](docs/DEMO_RECORDING_GUIDE.md) を参照してください。)*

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
