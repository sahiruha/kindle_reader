#!/bin/bash
# 目的: Kindleウィンドウの位置とサイズを自動取得し、その領域をキャプチャ。
#      直前キャプチャとMD5が同じ状態が連続したら自動停止（ページ終端想定）。
# 使い方:
#   ./kindle_capture.sh [-n 最大保存枚数] [-t 同一連続閾値] [-i 間隔秒] [-o 出力ディレクトリ]
# 例:
#   ./kindle_capture.sh -n 500 -t 3 -i 1.5
# 注意: macOSの「アクセシビリティ」権限でTerminal/Scriptに許可が必要。

set -euo pipefail

# ==== デフォルト設定 ====
MAX_SAVE=300        # -n: 最大保存枚数（保存したユニーク画像の枚数でカウント）
THRESHOLD=2         # -t: 同一画像の連続回数がこの値に達したら停止
INTERVAL=1.5        # -i: ページ送り後の待機秒
OUTDIR=""           # -o: 出力先（未指定なら自動生成）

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

# Kindle起動 & 最前面化
open -a "Amazon Kindle"
sleep 5
osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to set frontmost to true'
sleep 1

# ウィンドウ座標とサイズ取得（失敗時はエラー）
read X Y W H <<< "$(osascript -e '
tell application "System Events" to tell process "Amazon Kindle"
  set {xPos, yPos} to position of window 1
  set {w, h} to size of window 1
  return xPos & " " & yPos & " " & w & " " & h
end tell' 2>/dev/null || true)"

if [[ -z "${X:-}" || -z "${Y:-}" || -z "${W:-}" || -z "${H:-}" ]]; then
  echo "ウィンドウ情報の取得に失敗。Kindleが起動しているか、アクセシビリティ権限を確認してください。" >&2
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

# 一時ファイル
tmp_png="$(mktemp -t kindle_cap_XXXXXX.png)"

cleanup() {
  rm -f "$tmp_png" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# メインループ（保存枚数で上限管理）
while (( saved < MAX_SAVE )); do
  # キャプチャを一時ファイルに保存（音なし・ポインタ非表示）
  screencapture -x -R${X},${Y},${W},${H} "$tmp_png"

  # MD5取得（macOS標準md5の静かな出力）
  cur_hash="$(md5 -q "$tmp_png")"

  if [[ "$cur_hash" == "$prev_hash" && -n "$prev_hash" ]]; then
    ((same_count++))
    echo "重複検知: ${same_count}/${THRESHOLD}"

    # 閾値到達で停止（同一画面が続く＝終端想定）
    if (( same_count >= THRESHOLD )); then
      echo "同一画像が連続で${THRESHOLD}回。終了します。"
      break
    fi
  else
    # 変化あり → 保存 & カウンタリセット
    same_count=0
    ((saved++))
    out="${OUTDIR}/kindle_${saved}_$(timestamp).png"
    cp "$tmp_png" "$out"
    echo "[${saved}] 保存: $(basename "$out")"
  fi

  # 次ページへ（スペース）
  osascript -e 'tell application "System Events" to key code 49' >/dev/null 2>&1
  prev_hash="$cur_hash"
  # 待機
  sleep "$INTERVAL"
done

echo "=== 完了: 保存 ${saved} 枚 ==="

