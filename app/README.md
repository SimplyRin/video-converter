# DiscordVideo Qt

C++20 と Qt Quick/QML で実装する DiscordVideo の Windows / macOS 版です。

## 必要なもの

- CMake 3.21 以降
- Qt 6.8 以降
  - Qt Core
  - Qt Quick / Qt Quick Controls
  - Qt Multimedia
  - Qt Network
- C++20 対応コンパイラ
- GPL 版の FFmpeg と FFprobe (libx264 対応ビルド)

## ビルド

Qtのインストール先を `CMAKE_PREFIX_PATH` または `Qt6_DIR` で指定してください。

```sh
cmake -S app -B app/build -DCMAKE_BUILD_TYPE=Release
cmake --build app/build --config Release
```

Qt Creator では `app/CMakeLists.txt` を直接開けます。

VS Codeでは推奨拡張機能をインストール後、`DiscordVideo (Debug)`または
`DiscordVideo (Release)`を選んで`F5`を押すと、選択した構成のConfigure、Build、起動を続けて
実行できます。ビルド成果物は`app/build/vscode-{debug,release}-{windows,macos}/`に作成します。

## FFmpeg

アプリは次の順にFFmpegとFFprobeを検索します。

1. OS のアプリデータディレクトリにある `tools/ffmpeg/current/`
2. DiscordVideo 実行ファイルの隣にある `tools/ffmpeg/`
3. DiscordVideo 実行ファイルと同じディレクトリ
4. `PATH`

Windows では `ffmpeg.exe` と `ffprobe.exe`、macOS では `ffmpeg` と `ffprobe` を配置してください。

自動ダウンロード機能を実装するときも、検証済みのファイルをアプリデータディレクトリの `tools/ffmpeg/current/` へ配置することで、そのまま利用できます。

GitHub Actionsが作成するリリースZIPでは、実行ファイルを基準にした`tools/ffmpeg/`へGPL版の
FFmpegとFFprobeを配置済みです。Windows x64版はBtbN/FFmpeg-Buildsを使用し、macOS arm64版は
FFmpeg 8.1.2とx264をリリース処理内でビルドします。
macOS用のビルド成果物は、ソース識別情報と対象OS/CPUが同じ場合にGitHub Actions Cacheから
検証して再利用します。

Windows版はルートの`DiscordVideo.exe`を起動します。これは外部DLLに依存しない小さなランチャーで、
`bin/DiscordVideoApp.exe`を起動します。Qt DLL、Qtプラグイン、QML、FFmpegはすべて`bin/`にまとめます。

## 実装済み機能

- ファイル選択とドラッグ＆ドロップ
- JavaFX 版に近い固定サイズのメイン画面
- Qt Multimedia による動画プレビュー
- 複数ビデオトラックの選択とプレビューへの即時反映
- 複数音声トラックの選択、プレビューでの同期ミックス、トラック別ゲイン調整、1トラックへのミックス
- 再生中のトラック別リアルタイム音量メーター（dBFS）
- 音声トラックの全選択・全解除、ソロモニター、リアルタイム音量波形
- 平均音量を解析しておすすめゲインを算出・適用する音量ミキサー
- 自動調整時の解析範囲確認と、トラックごとの解析進行率表示
- 再生、一時停止、シーク、トリミング範囲指定
- FFprobe による動画時間取得
- 出力するファイル形式を MP4 / MKV / MOV / WebM / AVI / MPEG (.mpg) / MPEG-TS / WMV / FLV / GIF から選択
- 映像コーデックは形式に合うものから選択: H.264 / H.265 (HEVC) / AV1 / VP9 / VP8 / MPEG-4 / MPEG-2 / MPEG-1 /
  Motion JPEG / ProRes 422 / WMV8 / FLV1 / GIF
- 音声は形式に合わせて AAC / Opus / MP3 (libmp3lame がなければ AC-3) / MP2 / WMA
- 変換方法を 3 通りから選択: ファイルサイズ指定 / 画質指定 (品質重視 / 標準 / 速度重視 / カスタム) / 映像ビットレート指定
  (GIF、ProRes、Motion JPEG は画質指定のみ)
- 選択できる形式とコーデックは、使用している FFmpeg が対応するものだけが表示されます
  (macOS 版の同梱 FFmpeg では、AV1、VP9、VP8、WebM は使えません)
- WindowsのNVENC、Quick Sync、AMFおよびmacOSのVideoToolboxによる任意のGPUエンコード
- GPUエンコードを利用できない場合の CPU エンコード (libx264 / libx265 / libsvtav1 / libvpx-vp9 / mpeg4 など) への自動フォールバック
- トリミング範囲と選択トラックを`-c copy`で無劣化の一時MKVへ保存してから行う最終エンコード
- 一時MKVをエンコード完了後に削除する任意オプション（既定では保持）
- 起動後にGitHub Releaseを非同期確認し、更新がある場合に情報ボタンで通知
- 設定に応じたGitHub Pre-releaseの更新確認（プリリリース版アプリでは自動的に有効）
- アプリ情報画面から最新のGitHub Releaseページを開くアップデート案内
- FFmpeg の進捗表示とキャンセル
- Windows Explorer / macOS Finder での出力ファイル表示
