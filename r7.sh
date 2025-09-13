#!/bin/bash
# 目的: Kindleウィンドウ領域を自動取得し、MD5で重複検知しつつ自動停止するキャプチャ

set -euo pipefail

# ==== デフォルト設定 ====
MAX_SAVE=300        # -n: 保存上限（ユニーク画像枚数）
THRESHOLD=2         # -t: 同一画像連続回数で停止
INTERVAL=1.5        # -i: ページ送り後の待機秒
OUTDIR=""           # -o: 出力先

while getopts "n:t:i:o:" opt; do
  case "$opt" in
    n) MAX_SAVE="${OPTARG}" ;;
    t) THRESHOLD="${OPTARG}" ;;
    i) INTERVAL="${OPTARG}" ;;
    o) OUTDIR="${OPTARG}" ;;
  esac
done

timestamp() { date +%Y%m%d_%H%M%S; }

echo "=== Kindle自動スクリーンショット開始 ==="

# 起動 & 最前面
open -a "Amazon Kindle" || true
sleep 5
osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to set frontmost to true' || true
sleep 1

# --- ウィンドウ矩形取得（堅牢化） ---
get_rect_raw() {
  # 1) スペース区切りでテキスト化して返す
  osascript <<'APPLES' 2>/dev/null || true
tell application "System Events" to tell process "Amazon Kindle"
  set {xPos, yPos} to position of window 1
  set {w, h} to size of window 1
  return (xPos as text) & " " & (yPos as text) & " " & (w as text) & " " & (h as text)
end tell
APPLES
}

get_rect_fallback() {
  # 2) {{65, 344}, {1569, 1509}} のような出力を数字4つに正規化
  osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to get {position, size} of window 1' 2>/dev/null \
  | sed -E 's/[^0-9]+/ /g' | awk '{print $1,$2,$3,$4}'
}

RAW="$(get_rect_raw)"
# 期待形式: "x y w h"（半角スペース区切り、各フィールドが整数）
if [[ ! "$RAW" =~ ^[0-9]+[[:space:]][0-9]+[[:space:]][0-9]+[[:space:]][0-9]+$ ]]; then
  RAW="$(get_rect_fallback)"
fi

read X Y W H <<< "$RAW"

# 最終バリデーション
if ! [[ "$X" =~ ^[0-9]+$ && "$Y" =~ ^[0-9]+$ && "$W" =~ ^[0-9]+$ && "$H" =~ ^[0-9]+$ ]]; then
  echo "ウィンドウ情報の取得に失敗（RAW='$RAW'）。アクセシビリティ権限やKindle起動状態を確認してください。" >&2
  exit 1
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
tmp_png="$(mktemp -t kindle_cap_XXXXXX.png)"

cleanup() { rm -f "$tmp_png" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# メインループ
while (( saved < MAX_SAVE )); do
  # キャプチャ（-x:音なし、-R:矩形）
  screencapture -x -R${X},${Y},${W},${H} "$tmp_png"

  cur_hash="$(md5 -q "$tmp_png")"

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

  # ページ送り（スペース＝key code 49）。右矢印にしたい場合は 124。
  osascript -e 'tell application "System Events" to key code 49' >/dev/null 2>&1
  prev_hash="$cur_hash"
  sleep "$INTERVAL"
done

echo "=== 完了: 保存 ${saved} 枚 ==="

