# Kindle Capture to PDF

Kindle アプリのページを自動キャプチャし、書籍タイトルでフォルダ整理して PDF 化するツール群（macOS 専用）。

## セットアップ

### 1. 前提ツール

```bash
# Homebrew
brew install cliclick    # マウス操作（gb.sh で使用）

# Ollama（ローカルLLM）
brew install ollama
ollama pull gpt-oss:20b  # タイトル抽出用モデル
ollama serve             # サーバ起動（バックグラウンドで実行）
```

### 2. Python 環境

```bash
python3 -m venv venv
source venv/bin/activate
pip install -U img2pdf pillow python-dotenv requests
```

### 3. OCR バイナリのビルド

```bash
xcrun swiftc ocr.swift -o ocr
xcrun swiftc ocr_find.swift -o ocr_find
```

### 4. 環境変数

`.env` ファイルをリポジトリ直下に作成：

```bash
# 任意（デフォルト値あり）
OLLAMA_MODEL=gpt-oss:20b
OLLAMA_HOST=http://localhost:11434
```

> **注意:** 以前使用していた `GOOGLE_AI_API_KEY`（Gemini API）は不要になりました。すべてローカル LLM（Ollama）で完結します。
> 既にキーを発行済みの場合は [Google Cloud コンソール](https://console.cloud.google.com/apis/credentials) で無効化してください。

### セキュリティ

- `.env` は `.gitignore` に含まれており、git にコミットされません
- API キーやシークレットをコード内にハードコードしないでください
- `.env` に秘匿情報を書く場合は必ず `.gitignore` に含まれていることを確認してください

## 使い方

### 基本フロー

```
1. キャプチャ  →  2. タイトル抽出 & リネーム  →  3. PDF 生成
   gb.sh             rename.sh / gemi.py           create_pdf.py
```

### Step 1: Kindle キャプチャ

```bash
./gb.sh -o ~/Desktop/KindleCaps_YYYYMMDD
```

Kindle アプリを起動し、ページ送り + スクリーンショットを繰り返します。
重複画像を検知すると自動停止し、次の書籍へ進みます。

主なオプション：

| オプション | デフォルト | 説明 |
|-----------|-----------|------|
| `-n` | 3000 | 保存上限枚数 |
| `-t` | 2 | 同一画像の連続回数で停止 |
| `-i` | 0.15 | ページ送り後の待機秒 |
| `-k` | 49 (スペース) | ページ送りキーコード |
| `-q` | 70 | JPEG 画質 (1-100) |
| `-c` | 0 | キャプチャ領域のトリム px |
| `-b` | - | 書籍オープン済みモード |
| `-m` | - | 計測モード |

### Step 2: タイトル抽出 & リネーム

```bash
./rename.sh              # デフォルト: ~/Desktop 内の KindleCaps_* を処理
./rename.sh /path/to/dir # 指定ディレクトリを処理
./rename.sh -n           # ドライラン（変更なし）
```

- 各ディレクトリの最終ページ画像を OCR → Ollama でタイトル抽出
- `KindleCaps_YYYYMMDD` を書籍タイトルにリネーム
- 同名ディレクトリが既存の場合はページをマージ
- 6 枚以下のディレクトリはスキップ（不完全なキャプチャ）

### Step 3: PDF 生成

```bash
# ディレクトリごとに個別 PDF
python create_pdf.py /path/to/BookDir

# 複数ディレクトリを 1 つの PDF に結合
python create_pdf.py --merge /path/to/out.pdf /path/BookDir1 /path/BookDir2
```

## ファイル構成

```
├── gb.sh              # キャプチャ（メインスクリプト）
├── rename.sh          # タイトル抽出のバッチ実行
├── gemi.py            # OCR + LLM タイトル抽出 + リネーム
├── create_pdf.py      # JPG → PDF 変換
├── ocr.swift          # macOS Vision OCR（ソース）
├── ocr_find.swift     # テキスト座標検出（ソース）
├── ocr                # ocr.swift のビルド済みバイナリ
├── ocr_find           # ocr_find.swift のビルド済みバイナリ
├── levelup.mp3        # 完了通知音
├── NotoSansJP-*.ttf   # 日本語フォント
├── .env               # 環境変数（git 管理外）
└── .gitignore         # 秘匿ファイルの保護
```
