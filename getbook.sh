#!/bin/bash
# 目的: Kindleウィンドウ領域を自動取得してスクリーンショットを連続保存。
#       高速モード（縮小サムネイルでハッシュ）やページ送りキー指定、領域トリムをサポート。
#       改良点: デフォルトの待機を短めにし、重複検知を高速化できるオプションを追加。

set -euo pipefail

# ==== デフォルト設定 ====
MAX_SAVE=3000        # -n: 保存上限（ユニーク画像枚数）
THRESHOLD=2         # -t: 同一画像連続回数で停止
INTERVAL=0.15        # -i: ページ送り後の待機秒（デフォルトを短めに）
OUTDIR=""
FAST_HASH=0         # -f: 高速ハッシュモード（縮小してmd5）
KEYCODE=49         # -k: ページ送りに使う key code（124 = 右矢印, 49 = スペース）
TRIM=0              # -c: キャプチャ領域を四方からトリムするピクセル数（例 20）
THUMB_MAX=128       # サムネイル最大辺(px) （高速ハッシュ時）

usage() {
  cat <<USAGE
使い方: $0 [-n max_save] [-t threshold] [-i interval] [-o outdir] [-f] [-k keycode] [-c trim_px]
  -n: 保存上限 (default ${MAX_SAVE})
  -t: 同一画像連続回数で停止 (default ${THRESHOLD})
  -i: 待機秒 (default ${INTERVAL})
  -o: 出力先ディレクトリ
  -f: 高速ハッシュを有効 (縮小サムネイルで md5)
  -k: ページ送り key code (default ${KEYCODE})
  -c: キャプチャ領域を四方からトリムする px (default ${TRIM})
USAGE
}

while getopts "n:t:i:o:fk:c:h" opt; do
  case "$opt" in
    n) MAX_SAVE="${OPTARG}" ;;
    t) THRESHOLD="${OPTARG}" ;;
    i) INTERVAL="${OPTARG}" ;;
    o) OUTDIR="${OPTARG}" ;;
    f) FAST_HASH=1 ;;
    k) KEYCODE="${OPTARG}" ;;
    c) TRIM="${OPTARG}" ;;
    h) usage; exit 0 ;;
  esac
done

timestamp() { date +%Y%m%d_%H%M%S; }

echo "=== Kindle自動スクリーンショット開始 ==="
echo "設定: MAX_SAVE=${MAX_SAVE}, THRESHOLD=${THRESHOLD}, INTERVAL=${INTERVAL}, FAST_HASH=${FAST_HASH}, KEYCODE=${KEYCODE}, TRIM=${TRIM}"

# Kindle を前面に
open -a "Amazon Kindle" || true
sleep 4
osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to set frontmost to true' || true
sleep 0.6

# ウィンドウ矩形取得
get_rect_raw() {
  osascript <<'APPLES' 2>/dev/null || true
tell application "System Events" to tell process "Amazon Kindle"
  set {xPos, yPos} to position of window 1
  set {w, h} to size of window 1
  return (xPos as text) & " " & (yPos as text) & " " & (w as text) & " " & (h as text)
end tell
APPLES
}

get_rect_fallback() {
  osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to get {position, size} of window 1' 2>/dev/null \
  | sed -E 's/[^0-9]+/ /g' | awk '{print $1,$2,$3,$4}'
}

RAW="$(get_rect_raw)"
if [[ ! "$RAW" =~ ^[0-9]+[[:space:]][0-9]+[[:space:]][0-9]+[[:space:]][0-9]+$ ]]; then
  RAW="$(get_rect_fallback)"
fi

read X Y W H <<< "$RAW"

if ! [[ "$X" =~ ^[0-9]+$ && "$Y" =~ ^[0-9]+$ && "$W" =~ ^[0-9]+$ && "$H" =~ ^[0-9]+$ ]]; then
  echo "ウィンドウ情報の取得に失敗（RAW='$RAW'）。アクセシビリティ権限やKindle起動状態を確認してください。" >&2
  exit 1
fi

# トリム適用（四方同じpx）
if (( TRIM > 0 )); then
  X=$((X + TRIM))
  Y=$((Y + TRIM))
  W=$((W - TRIM*2))
  H=$((H - TRIM*2))
  if (( W <= 0 || H <= 0 )); then
    echo "トリム値が大きすぎます。終了。" >&2
    exit 1
  fi
fi

echo "領域: x=${X}, y=${Y}, w=${W}, h=${H}"

# 出力ディレクトリ
if [[ -z "$OUTDIR" ]]; then
  OUTDIR="${HOME}/Desktop/KindleCaps_$(timestamp)"
fi
mkdir -p "$OUTDIR"
echo "出力先: $OUTDIR"

# 内部状態
prev_hash=""
same_count=0
saved=0
tmp_png="$(mktemp -t kindle_cap_XXXXXX).png"
tmp_thumb="$(mktemp -t kindle_thumb_XXXXXX)"

cleanup() { rm -f "$tmp_png" "$tmp_thumb" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# 便利関数: 画像からハッシュを得る（高速モード対応）
hash_of_last_capture() {
  if (( FAST_HASH == 1 )); then
    # サムネイル化して md5 を取る（ディスクIOはあるが小さくて速い）
    # sips を使う（mac 標準）。thumb は jpg にする。
    thumb="${tmp_thumb}.jpg"
    sips -Z ${THUMB_MAX} "$tmp_png" --out "$thumb" >/dev/null 2>&1 || cp "$tmp_png" "$thumb"
    md5 -q "$thumb"
  else
    md5 -q "$tmp_png"
  fi
}

# メインループ
while (( saved < MAX_SAVE )); do
  # キャプチャ
  screencapture -x -R${X},${Y},${W},${H} "$tmp_png" || { echo "screencapture 失敗"; break; }

  cur_hash="$(hash_of_last_capture)"

  if [[ "$cur_hash" == "$prev_hash" && -n "$prev_hash" ]]; then
    ((same_count++))
    echo "重複検知: ${same_count}/${THRESHOLD}"
    if (( same_count >= THRESHOLD )); then
      echo "同一画像が連続で${THRESHOLD}回。終了します。"
      break
    fi
  else
    same_count=0
    ((saved++))
    out="${OUTDIR}/kindle_${saved}_$(timestamp).png"
    cp "$tmp_png" "$out"
    echo "[${saved}] 保存: $(basename "$out")"
  fi

  # ページ送り（key code 指定）
  osascript -e "tell application \"System Events\" to key code ${KEYCODE}" >/dev/null 2>&1 || true

  prev_hash="$cur_hash"
  sleep "$INTERVAL"
done

echo "=== 完了: 保存 ${saved} 枚 ==="
