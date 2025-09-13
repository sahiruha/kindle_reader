#!/bin/bash

# 入力フォルダの設定（デフォルトは ~/Desktop）
INPUT_DIR="${1:-~/Desktop}"

# パスの展開（~ を実際のパスに）
INPUT_DIR=$(eval echo "$INPUT_DIR")

# 入力ディレクトリの存在確認
if [ ! -d "$INPUT_DIR" ]; then
    echo "エラー: 入力フォルダが存在しません: $INPUT_DIR"
    exit 1
fi

# 入力ディレクトリの末尾のスラッシュを除去
INPUT_DIR="${INPUT_DIR%/}"

# ディレクトリ名（例: MyNovel）
DIR_NAME="${INPUT_DIR##*/}"

# 親ディレクトリ（1つ上の階層、例: ~/Desktop）
PARENT_DIR="${INPUT_DIR%/*}"

# OUTPUT_PDF の設定（引数2がなければ自動生成）
if [ -z "${2:-}" ]; then
    OUTPUT_PDF="$PARENT_DIR/$DIR_NAME.pdf"
else
    OUTPUT_PDF=$(eval echo "$2")
fi

echo "=== Kindle画像をPDFに変換 ==="
echo "入力フォルダ: $INPUT_DIR"
echo "出力PDF: $OUTPUT_PDF"
echo

# ImageMagick の確認
if ! command -v magick &> /dev/null; then
    echo "エラー: ImageMagickがインストールされていません"
    echo "インストール方法: brew install imagemagick"
    exit 1
fi

# kindle_*.png ファイルを検索
TEMP_LIST="/tmp/kindle_files_$$.txt"
find "$INPUT_DIR" -name "kindle_*.png" -type f | sort > "$TEMP_LIST"

# ファイルが見つからないか、空の場合
if [ ! -s "$TEMP_LIST" ]; then
    echo "エラー: 指定フォルダにKindle画像（kindle_*.png）が見つかりません"
    rm -f "$TEMP_LIST"
    exit 1
fi

# 画像数をカウント
count=$(wc -l < "$TEMP_LIST" | tr -d ' ')
echo "処理する画像数: $count 枚"
echo

# PDF作成中
echo "PDF作成中..."
magick convert \
    -quality 100 \
    -density 150 \
    @"$TEMP_LIST" \
    "$OUTPUT_PDF"

# 結果の確認
if [ -f "$OUTPUT_PDF" ]; then
    size=$(du -h "$OUTPUT_PDF" | cut -f1)
    echo
    echo "=== 完了 ==="
    echo "PDFファイルが作成されました: $OUTPUT_PDF"
    echo "ファイルサイズ: $size"
else
    echo "=== エラー ==="
    echo "PDFファイルの作成に失敗しました"
    rm -f "$TEMP_LIST"
    exit 1
fi

# 一時ファイルの削除
rm -f "$TEMP_LIST"
