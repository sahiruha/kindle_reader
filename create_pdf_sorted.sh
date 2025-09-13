#!/bin/bash
# 目的: 複数ディレクトリにある kindle_<page>_<YYYYMMDD>_<HHMMSS>.* 形式の画像を
#       ディレクトリ毎にPDF化（デフォルト）または --merge 出力.pdf で1つにまとめる。
#       追加対策: img2pdf 使用時に ImageMagick(convert) があれば透明(alpha)を自動で除去して
#       SMask 警告や透過問題が出ないようにする。
#
# 使い方:
#   個別PDF:
#     ./create_pdf_kindle_multi.sh dir1 dir2 ...
#   まとめて1つに:
#     ./create_pdf_kindle_multi.sh --merge /path/to/out.pdf dir1 dir2 ...
#
set -euo pipefail

usage() {
  cat <<EOF
Usage:
  個別PDF:
    $0 dir1 dir2 ...
  まとめて1つに:
    $0 --merge /path/to/out.pdf dir1 dir2 ...
EOF
  exit 1
}

if [ $# -lt 1 ]; then usage; fi

MERGE=false
OUT_MERGE=""
if [ "$1" = "--merge" ]; then
  if [ $# -lt 3 ]; then usage; fi
  MERGE=true
  OUT_MERGE="$2"
  shift 2
fi

if [ $# -lt 1 ]; then usage; fi

# コマンド検出
HAS_IMG2PDF=false
HAS_CONVERT=false
if command -v img2pdf >/dev/null 2>&1; then HAS_IMG2PDF=true; fi
if command -v convert >/dev/null 2>&1; then HAS_CONVERT=true; fi

# 優先ツール: img2pdf があればそれを使う（画質劣化なし）。なければ convert を使う。
if [ "$HAS_IMG2PDF" = true ]; then
  TOOL="img2pdf"
elif [ "$HAS_CONVERT" = true ]; then
  TOOL="convert"
else
  echo "エラー: img2pdf か ImageMagick(convert) のいずれかをインストールしてください。"
  exit 1
fi

# ファイル列挙 helper（null 区切り）
list_files_in_dir() {
  local dir="$1"
  find "$dir" -maxdepth 1 -type f \( -iname 'kindle_*' -o -iname 'Kindle_*' \) -print0
}

# 主要処理: null区切りリスト -> ソート -> （必要なら平坦化）-> PDF 作成
make_pdf_from_null_list() {
  local nullfile="$1"
  local outpdf="$2"

  if [ ! -s "$nullfile" ]; then
    echo "警告: 変換対象がありません: $nullfile"
    return 1
  fi

  mkdir -p "$(dirname "$outpdf")"

  if [ "$TOOL" = "img2pdf" ]; then
    if [ "$HAS_CONVERT" = true ]; then
      # convert があれば全ファイルを平坦化コピーしてから img2pdf に渡す（透明→白）
      TMPDIR="$(mktemp -d)"
      i=1
      # ソートして順に処理（ページ番号->timestamp）
      tr '\0' '\n' < "$nullfile" | sed '/^$/d' | sort -t_ -k2,2n -k3,4 | while IFS= read -r f; do
        seq=$(printf "%06d" "$i")
        # flatten alpha -> white background, produce JPEG to save space
        convert "$f" -background white -alpha remove -alpha off "$TMPDIR/${seq}.jpg"
        i=$((i+1))
      done
      echo "情報: 平坦化コピーを作成しました（透明部を白で埋めます）。処理件数=$((i-1))"
      img2pdf "$TMPDIR"/*.jpg -o "$outpdf"
      rm -rf "$TMPDIR"
    else
      # convert 無し: そのまま img2pdf（警告は出るが処理は行われる）
      echo "警告: ImageMagick(convert) が無いため、透明チャンネルを事前除去できません。SMask 警告が出る可能性があります。"
      tr '\0' '\n' < "$nullfile" | sed '/^$/d' | sort -t_ -k2,2n -k3,4 | while IFS= read -r f; do printf '%s\0' "$f"; done | xargs -0 img2pdf -o "$outpdf"
    fi
  else
    # TOOL = convert の場合（convertで直接PDF作成）。order 保証のため symlink を作る。
    TMPDIR="$(mktemp -d)"
    i=1
    tr '\0' '\n' < "$nullfile" | sed '/^$/d' | sort -t_ -k2,2n -k3,4 | while IFS= read -r f; do
      seq=$(printf "%06d" "$i")
      # convert に直接渡すので symlink 名を付ける（ここでも透明は除去）
      if [ "$HAS_CONVERT" = true ]; then
        convert "$f" -background white -alpha remove -alpha off "$TMPDIR/${seq}.jpg"
      else
        ln -s "$f" "$TMPDIR/${seq}.jpg"
      fi
      i=$((i+1))
    done
    convert "$TMPDIR"/*.jpg "$outpdf"
    rm -rf "$TMPDIR"
  fi
}

# マージモード
if [ "$MERGE" = true ]; then
  ALL_NULL="$(mktemp)"
  : > "$ALL_NULL"
  total=0
  for d in "$@"; do
    if [ ! -d "$d" ]; then
      echo "警告: ディレクトリが見つかりません（スキップ）: $d"
      continue
    fi
    list_files_in_dir "$d" >> "$ALL_NULL"
    cnt=$(find "$d" -maxdepth 1 -type f \( -iname 'kindle_*' -o -iname 'Kindle_*' \) | wc -l)
    total=$((total + cnt))
  done

  if [ "$total" -eq 0 ]; then
    echo "エラー: どのディレクトリにも変換対象ファイルがありません。"
    rm -f "$ALL_NULL"
    exit 1
  fi

  echo "情報: 合計 $total 件を結合して $OUT_MERGE を作成します。ツール=$TOOL"
  make_pdf_from_null_list "$ALL_NULL" "$OUT_MERGE" || { echo "変換失敗"; rm -f "$ALL_NULL"; exit 1; }
  rm -f "$ALL_NULL"
  echo "完了: $OUT_MERGE （$total 画像）"
  exit 0
fi

# 個別PDFモード
for d in "$@"; do
  if [ ! -d "$d" ]; then
    echo "警告: ディレクトリが見つかりません（スキップ）: $d"
    continue
  fi

  # 出力名: <dir>.pdf（絶対パス）
  out_pdf="$(realpath "$d").pdf"
  if [ -z "$out_pdf" ]; then out_pdf="${d%/}.pdf"; fi

  NULLLIST="$(mktemp)"
  : > "$NULLLIST"
  list_files_in_dir "$d" > "$NULLLIST" || true

  cnt=$(find "$d" -maxdepth 1 -type f \( -iname 'kindle_*' -o -iname 'Kindle_*' \) | wc -l)
  if [ "$cnt" -eq 0 ]; then
    echo "スキップ: 変換対象がありません: $d"
    rm -f "$NULLLIST"
    continue
  fi

  echo "処理: $d -> $out_pdf (対象: $cnt 件) ツール=$TOOL"
  make_pdf_from_null_list "$NULLLIST" "$out_pdf" || { echo "変換失敗: $d"; rm -f "$NULLLIST"; continue; }
  rm -f "$NULLLIST"
  echo "完了: $out_pdf"
done

exit 0
