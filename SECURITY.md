# Security & Privacy Policy

ScriptTracker は発表原稿・マイク音声・API 認証情報を扱う macOS ネイティブアプリとして、以下のセキュリティおよびプライバシー保護原則を採用しています。

## 1. 音声認識エンジン別データフロー

| エンジン | 音声データの送信先 | 認証情報の保存先 | デフォルト状態 |
| --- | --- | --- | --- |
| **Apple 純正 (`SFSpeechRecognizer`)** | Apple オンデバイス認識（設定でオンデバイス優先可） | 不要 | デフォルト |
| **Cohere 2.0 Nano ローカル (`mlx-audio`)** | `localhost` のみ（外部ネットワーク送信なし） | 送信しない（コードレベルで `Authorization` ヘッダーを遮断） | 任意選択 |
| **Cohere 2.0 API** | `https://api.cohere.com/v2/audio/transcriptions` | macOS Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`） | 任意選択（自動クラウド切替はデフォルト OFF） |

## 2. 実装済みセキュリティ境界

- **認証情報の Keychain 保護 (`KeychainCredentialStore`)**: Cohere API トークンは macOS Keychain に保存し、iCloud 同期・バックアップから除外されます。旧バージョンの `UserDefaults` に残存する値は起動時に自動移行し即座に削除します。
- **コマンドインジェクション防止 (`CohereSecurityValidator`)**: ローカル推論サーバーの起動は `/bin/sh -c` を一切使用せず、`Process.executableURL` + `arguments` 配列で直接起動します。モデル ID は許可リスト／厳格正規表現で検証し、ポートは `1024...65535` に制限しています。
- **バイナリ＆環境変数検証**: 実行ファイルはシンボリックリンク解決後に通常ファイルかつ world-writable（`0o022`）でないことを検証し、`DYLD_INSERT_LIBRARIES` や `PYTHONPATH` を継承しない最小環境辞書で起動します。
- **ログ内トークンマスク**: サブプロセスの標準出力・標準エラーは 120 行のリングバッファへ格納する前に `Bearer` トークン等を `[REDACTED]` へ自動置換します。
- **録音データのプライバシー保護 (`RecordingPrivacyManager`)**: 一時録音ディレクトリは POSIX `0700`、音声ファイルは `0600` で保存し、`isExcludedFromBackup = true` により Time Machine バックアップから除外されます。保持ポリシー（文字起こし後自動削除 / 7日保持 / 手動管理）およびワンクリック全削除に対応します。
- **画面共有・ミラーリング保護**: 最前面 HUD には `NSWindow.sharingType = .none` を設定し Zoom / Meet 等の画面共有への映り込みを防止するほか、`DisplayMirroringMonitor` が `CGDisplayIsInMirrorSet` で外部プロジェクターのミラーリング状態を検知して警告します。

## 3. 脆弱性のご報告

セキュリティ上の問題を発見された場合は、公開 Issue ではなく GitHub Security Advisories（またはリポジトリ管理者への直接連絡）を通じてご報告ください。
