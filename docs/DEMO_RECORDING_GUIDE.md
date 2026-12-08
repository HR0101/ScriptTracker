# Demo Recording Guide

ポートフォリオおよび `README.md` 掲載用の **10〜15秒デモ動画（GitHubネイティブ埋め込み用 MP4）** および **軽量GIF（3MB未満）** を、再現性高く収録・生成するためのガイドです。

## 1. ターゲット仕様

| 項目 | GitHub動画（推奨メイン） | 同梱GIF（フォールバック） |
| :--- | :--- | :--- |
| 長さ | 12〜15秒 | 10〜14秒 |
| 解像度 | 1280×720（16:9）またはHUD中心クロップ | 幅 800〜960px（HUD文字が潰れないサイズ） |
| フレームレート | 30 fps | 12〜15 fps |
| ファイルサイズ | 5MB以下（H.264 / 無音） | **3MB未満**（2パスパレット最適化） |
| 保存先 | GitHub Issue/PR へD&DしてURL取得 | `docs/assets/demo-hud.gif` |

## 2. 収録前チェックリスト

- [ ] **通知オフ**: macOS の「集中モード」をオンにする
- [ ] **デスクトップ整理**: 個人情報・実社名・ブックマーク・通知バッジが映らない状態にする
- [ ] **ダミー台本を使用**: 下記の個人情報ゼロの架空サンプルを `Keyword Cue Mode` に読み込む
- [ ] **HUD配置**: カメラ（ノッチ）直下の中央に 360pt ミニマル HUD を配置する
- [ ] **オンデバイス強制確認**: `ON-DEVICE` 緑ドットと保護鍵アイコンが有効であることを確認する
- [ ] **画面共有プレビュー準備**: 自分の画面と画面共有先プレビューを比較できる状態にする

## 3. 収録用ダミー台本（個人情報ゼロ・STARサンプル）

```markdown
## STAR: 分散ログ検索基盤 LogPulse（架空サンプル）
- [S] 1日1.2億件のアクセスログ検索でタイムアウト多発
- [T] 目標: P95レイテンシを30%改善（1秒未満）
- [A] 転置インデックス分割と軽量キャッシュ層を内製
- [R] P95応答時間を420msへ短縮（2倍高速化）
- [?] 逆質問: 障害検知とオンコール体制の自動化度合い
```

## 4. 15秒デモ収録シナリオ

| 時間 | シーン | 操作・発話内容 | 伝えるポイント |
| :--- | :--- | :--- | :--- |
| **0:00 – 0:06** | **① カメラ直下 Keyword Cue Mode 音声追従** | ダミー台本の `[S] → [T] → [A] → [R]` を発話し、`30%`・`420ms` がリアルタイムで薄くチェックアウトされる様子を見せる。 | 視線をカメラから外さず要点の抜け漏れを防げる体験。 |
| **0:06 – 0:11** | **② Presenter-Only Overlay（非映り込み比較）** | 自分の画面（HUD表示あり）と、画面共有先プレビュー（HUD非表示）を並べて比較する。 | LT登壇や画面共有デモ時に聴衆の画面を邪魔しないネイティブ制御。 |
| **0:11 – 0:15** | **③ 詰まった瞬間の手動介入＆セッション終了** | `↓` / `Space` / `⌫` で即座に手動介入・Undoし、最後にセッション停止でキャッシュ破棄を完了する。 | 認識停滞時の即時リカバリとオンデバイス完結の安心感。 |

## 5. macOS 標準画面収録 → `ffmpeg` 最適化コマンド

### Step 1: 収録
1. `Cmd + Shift + 5` で「選択部分を収録」を選び、画面上部（カメラ直下HUD＋背景領域）を 16:9（推奨 `1280×720`）で囲む。
2. 収録して `raw_demo.mov` として保存する。

### Step 2: `ffmpeg` 2パスパレット最適化GIF（3MB未満）

```bash
INPUT="raw_demo.mov"
PALETTE="/tmp/scripttracker_palette.png"
OUTPUT_GIF="docs/assets/demo-hud.gif"

mkdir -p docs/assets

ffmpeg -y -i "$INPUT" \
  -vf "fps=14,scale=880:-1:flags=lanczos,palettegen=max_colors=128:stats_mode=diff" \
  "$PALETTE"

ffmpeg -y -i "$INPUT" -i "$PALETTE" \
  -lavfi "fps=14,scale=880:-1:flags=lanczos [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle" \
  "$OUTPUT_GIF"

ls -lh "$OUTPUT_GIF"
```

### Step 3: GitHub README ネイティブ埋め込み用 MP4

```bash
ffmpeg -y -i "$INPUT" \
  -an -c:v libx264 -pix_fmt yuv420p -crf 23 -preset slow -movflags +faststart \
  -vf "scale=1280:-2:flags=lanczos" \
  "docs/assets/demo-hud.mp4"
```
