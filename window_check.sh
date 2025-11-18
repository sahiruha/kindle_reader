#!/bin/bash
# 簡易テスト: Kindleアプリのウィンドウ位置取得と角への移動/クリック
# 目的: ウィンドウ矩形を取得し、左上/右下にマウスを移動（任意でクリック）

set -euo pipefail

APP_NAME="Amazon Kindle"
DO_CLICK=0
DELAY=0.6

usage() {
  cat <<USAGE
使い方: $0 [-a app_name] [-d delay_sec] [--click]
  -a: 対象アプリ名 (default: ${APP_NAME})
  -d: 各操作の待機秒 (default: ${DELAY})
  --click: 角でクリックも実行（移動のみがデフォルト）

例:
  $0                # Kindleを起動→矩形取得→左上/右下へ移動のみ
  $0 --click -d 1   # 角でクリックもしつつ、各操作1秒待機
USAGE
}

while (( "$#" )); do
  case "${1}" in
    -a)
      APP_NAME="${2:-}"; shift 2;;
    -d)
      DELAY="${2:-}"; shift 2;;
    --click)
      DO_CLICK=1; shift;;
    -h|--help)
      usage; exit 0;;
    --)
      shift; break;;
    *)
      # 不明オプション
      echo "不明なオプション: ${1}" >&2
      usage; exit 1;;
  esac
done

# 依存: cliclick（カーソル移動/クリック）
if ! command -v cliclick >/dev/null 2>&1; then
  echo "エラー: cliclick が見つかりません。'brew install cliclick' でインストールしてください。" >&2
  exit 1
fi

echo "=== ${APP_NAME} を前面化・起動 ==="
open -a "${APP_NAME}" || true
sleep 1.2
osascript -e "tell application \"System Events\" to tell process \"${APP_NAME}\" to set frontmost to true" || true
sleep 0.4

# ウィンドウ矩形取得
get_rect_raw() {
  osascript <<APPLES 2>/dev/null || true
tell application "System Events" to tell process "${APP_NAME}"
  if (count of windows) = 0 then return ""
  set {xPos, yPos} to position of window 1
  set {w, h} to size of window 1
  return (xPos as text) & " " & (yPos as text) & " " & (w as text) & " " & (h as text)
end tell
APPLES
}

get_rect_fallback() {
  osascript -e "tell application \"System Events\" to tell process \"${APP_NAME}\" to get {position, size} of window 1" 2>/dev/null \
  | sed -E 's/[^0-9]+/ /g' | awk '{print $1,$2,$3,$4}'
}

RAW="$(get_rect_raw)"
if [[ ! "$RAW" =~ ^[0-9]+[[:space:]][0-9]+[[:space:]][0-9]+[[:space:]][0-9]+$ ]]; then
  RAW="$(get_rect_fallback)"
fi

read -r X Y W H <<< "${RAW:-}"
if ! [[ "${X:-}" =~ ^[0-9]+$ && "${Y:-}" =~ ^[0-9]+$ && "${W:-}" =~ ^[0-9]+$ && "${H:-}" =~ ^[0-9]+$ ]]; then
  echo "エラー: ウィンドウ情報の取得に失敗しました。RAW='${RAW}'" >&2
  echo "- アプリが起動しているか、アクセシビリティ権限(システム環境設定 > プライバシーとセキュリティ > アクセシビリティ)を確認してください。" >&2
  exit 1
fi

TL_X=$X
TL_Y=$Y
BR_X=$((X + W - 1))
BR_Y=$((Y + H - 1))

echo "取得した矩形: x=${X}, y=${Y}, w=${W}, h=${H}"
echo "左上(TL): ${TL_X},${TL_Y} / 右下(BR): ${BR_X},${BR_Y}"

move_and_maybe_click() {
  local x="$1" y="$2" label="$3"
  echo "→ ${label} へ移動: ${x},${y}"
  cliclick m:${x},${y}
  sleep "${DELAY}"
  if (( DO_CLICK == 1 )); then
    echo "→ ${label} でクリック"
    cliclick c:${x},${y}
    sleep "${DELAY}"
  fi
}

move_and_maybe_click "${TL_X}" "${TL_Y}" "左上"
move_and_maybe_click "${BR_X}" "${BR_Y}" "右下"

echo "完了: 位置テストを実行しました。"

