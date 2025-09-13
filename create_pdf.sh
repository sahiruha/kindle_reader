#!/usr/bin/env bash
#
# 目的: 指定した複数の画像フォルダを順に処理して、各フォルダ内の画像をまとめて PDF に変換する。
#       - 引数で複数の入力フォルダを受け取る
#       - 出力先ディレクトリ指定可（-o）
#       - ファイル名はフォルダ名.pdf（例: /path/to/book1 -> book1.pdf）
#       - 優先: img2pdf（無劣化） -> fallback: ImageMagick magick convert
#
# 使い方:
#   ./convert_kindke.sh [-o /path/to/output_dir] /path/to/dir1 /path/to/dir2 ...
#
# 依存: img2pdf または ImageMagick の magick コマンド
#

set -euo pipefail

# === デフォルト設定 ===
OUTDIR=""
# parse options
while getopts ":o:" opt; do
  case ${opt} in
    o ) OUTDIR="${OPTARG}" ;;
    \? ) echo "Usage: $0 [-o output_dir] input_dir [input_dir ...]" >&2; exit 1 ;;
  esac
done
shift $((OPTIND -1))

# デフォルト入力が無ければカレントディレクトリを使う（意図的）
if [ "$#" -eq 0 ]; then
  echo "入力フォルダが指定されていません。処理するフォルダを1つ以上指定してください。"
  echo "Usage: $0 [-o output_dir] input_dir [input_dir ...]"
  exit 1
fi

# 出力ディレクトリが指定されている場合は存在チェック & 作成
if [ -n "$OUTDIR" ]; then
  mkdir -p "$OUTDIR"
fi

# enable nullglob so patterns that don't match disappear instead of being left literal
shopt -s nullglob

# decide which converter to use
if command -v img2pdf >/dev/null 2>&1; then
  CONVERTER="img2pdf"
elif command -v magick >/dev/null 2>&1; then
  CONVERTER="magick"
else
  echo "エラー: img2pdf も magick(ImageMagick) も見つかりません。どちらかをインストールしてください。" >&2
  exit 1
fi

# process each input folder
for dir in "$@"; do
  # normalize path
  dir=$(realpath "$dir" 2>/dev/null || printf '%s\n' "$dir")
  if [ ! -d "$dir" ]; then
    echo "スキップ: ディレクトリではありません -> ${dir}"
    continue
  fi

  # 優先順で画像を収集（kindle_*.png -> *.png -> *.jpg/jpeg）
  files=()
  # kindle_*.png を最優先 (Kindleキャプチャ想定)
  for f in "$dir"/kindle_*.png; do
    [ -f "$f" ] && files+=("$f")
  done
  # それ以外の png/jpg/jpeg
  for f in "$dir"/*.png "$dir"/*.jpg "$dir"/*.jpeg; do
    # すでに追加されていなければ追加（重複回避）
    [ -f "$f" ] && ! printf '%s\0' "${files[@]}" | grep -Fxzq -- "$(printf '%s' "$f")" 2>/dev/null && files+=("$f")
  done

  if [ "${#files[@]}" -eq 0 ]; then
    echo "スキップ: 画像が見つかりません -> ${dir}"
    continue
  fi

  # 出力ファイル名: 指定された OUTDIR があればそこに、なければ入力フォルダの親ディレクトリに出力
  base=$(basename "$dir")
  if [ -n "$OUTDIR" ]; then
    outpdf="${OUTDIR%/}/${base}.pdf"
  else
    outpdf="$(dirname "$dir")/${base}.pdf"
  fi

  # 既存ファイルがあれば上書き確認（非対話モードでは即上書き）
  if [ -f "$outpdf" ]; then
    echo "警告: 出力ファイルが既に存在するので上書きします -> ${outpdf}"
    rm -f "$outpdf"
  fi

  echo "処理中: ${dir} -> ${outpdf} (画像数: ${#files[@]})"

  if [ "$CONVERTER" = "img2pdf" ]; then
    # img2pdf に配列をそのまま渡す（スペース含むファイル名にも対応）
    img2pdf "${files[@]}" -o "$outpdf"
  else
    # ImageMagick を使う場合は magick convert を利用
    # 注意: magick の挙動はバージョンで差があるため、順序は配列の順で渡す
    magick convert "${files[@]}" "$outpdf"
  fi

  # 成功メッセージ
  if [ -f "$outpdf" ]; then
    echo "完了: ${outpdf}"
  else
    echo "エラー: PDF が作成されませんでした -> ${outpdf}" >&2
  fi
done

# restore shell options if needed (not strictly necessary here)
shopt -u nullglob
