#!/bin/bash
# 目的: Kindleウィンドウ領域を自動取得してスクリーンショットを連続保存。
#       高速モード（縮小サムネイルでハッシュ）やページ送りキー指定、領域トリムをサポート。
#       クリック座標は「Kindleウィンドウの左上座標」を基準に相対オフセットで算出。
#       ESC送信は: 初回前面化直後、各セッション開始時（CLICK1後）、リネーム後に実施。

set -euo pipefail

# ==== デフォルト設定 ====
MAX_SAVE=3000        # -n: 保存上限（ユニーク画像枚数）
THRESHOLD=2          # -t: 同一画像連続回数で停止
INTERVAL=0.15        # -i: ページ送り後の待機秒
OUTDIR=""
FAST_HASH=0          # -f: 高速ハッシュモード（縮小してmd5）
KEYCODE=49           # -k: ページ送りに使う key code（124 = 右矢印, 49 = スペース）
TRIM=0               # -c: キャプチャ領域を四方からトリムするピクセル数（例 20）
THUMB_MAX=128        # サムネイル最大辺(px) （高速ハッシュ時）
JPEG_QUALITY=70      # -q: JPEG画質 (1-100, default ${JPEG_QUALITY})
MEASURE_ONLY=0       # -m: スクショ計測後、そのまま最終ページまでキャプチャして終了
BOOK_MODE=0          # -b: 書籍を開いている前提でキャプチャ〜ページ送りのみを実行

usage() {
  cat <<USAGE
使い方: $0 [-n max_save] [-t threshold] [-i interval] [-o outdir] [-f] [-k keycode] [-c trim_px] [-q quality]
  -n: 保存上限 (default ${MAX_SAVE})
  -t: 同一画像連続回数で停止 (default ${THRESHOLD})
  -i: 待機秒 (default ${INTERVAL})
  -o: 出力先ディレクトリ
  -f: 高速ハッシュを有効 (縮小サムネイルで md5)
  -k: ページ送り key code (default ${KEYCODE})
  -c: キャプチャ領域を四方からトリムする px (default ${TRIM})
  -q: JPEG画質 (1-100, default ${JPEG_QUALITY})
  -m: スクショサイズ計測後、同じ領域で最終ページまでキャプチャして終了
  -b: 書籍オープン済み前提でキャプチャとページ送りのみ実行（ライブラリ戻り/renameを省略）
USAGE
}

while getopts "n:t:i:o:fk:c:q:hmb" opt; do
  case "$opt" in
    n) MAX_SAVE="${OPTARG}" ;;
    t) THRESHOLD="${OPTARG}" ;;
    i) INTERVAL="${OPTARG}" ;;
    o) OUTDIR="${OPTARG}" ;;
    f) FAST_HASH=1 ;;
    k) KEYCODE="${OPTARG}" ;;
    c) TRIM="${OPTARG}" ;;
    q) JPEG_QUALITY="${OPTARG}" ;;
    m) MEASURE_ONLY=1 ;;
    b) BOOK_MODE=1 ;;
    h) usage; exit 0 ;;
  esac
done

# JPEG画質のバリデーション
if ! [[ "$JPEG_QUALITY" =~ ^[0-9]+$ ]] || [ "$JPEG_QUALITY" -lt 1 ] || [ "$JPEG_QUALITY" -gt 100 ]; then
  echo "エラー: JPEG画質は1-100の範囲で指定してください。" >&2
  exit 1
fi

timestamp() { date +%Y%m%d_%H%M%S; }

echo "=== Kindle自動スクリーンショット開始 ==="
echo "設定: MAX_SAVE=${MAX_SAVE}, THRESHOLD=${THRESHOLD}, INTERVAL=${INTERVAL}, FAST_HASH=${FAST_HASH}, KEYCODE=${KEYCODE}, TRIM=${TRIM}, JPEG_QUALITY=${JPEG_QUALITY}, MEASURE_ONLY=${MEASURE_ONLY}, BOOK_MODE=${BOOK_MODE}"
if (( MEASURE_ONLY == 1 )); then
  echo "モード: スクショサイズ計測→最終ページまでキャプチャして終了"
fi
if (( BOOK_MODE == 1 )); then
  echo "モード: 書籍オープン済み前提でキャプチャ＆ページ送りのみ実施"
fi

# Kindle を前面に
open -a "Amazon Kindle" || true
sleep 2
osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to set frontmost to true' || true
sleep 0.6

# 初回のみ ESC（ダイアログ等を閉じる / key code 53 = ESC）
osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1 || true
sleep 0.1

# cliclick が必要（座標クリック）
if ! command -v cliclick >/dev/null 2>&1; then
  echo "エラー: cliclick が見つかりません。'brew install cliclick' でインストールしてください。" >&2
  exit 1
fi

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

# クリック位置の基準となるウィンドウ左上座標と元のウィンドウサイズを保持
WIN_X="$X"
WIN_Y="$Y"
WIN_W="$W"
WIN_H="$H"

if ! [[ "$X" =~ ^[0-9]+$ && "$Y" =~ ^[0-9]+$ && "$W" =~ ^[0-9]+$ && "$H" =~ ^[0-9]+$ ]]; then
  echo "ウィンドウ情報の取得に失敗（RAW='$RAW'）。アクセシビリティ権限やKindle起動状態を確認してください。" >&2
  exit 1
fi

# トリム適用（キャプチャ領域のみ。クリック基準はWIN_X/WIN_Y）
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

# 計測モード: 現在のキャプチャ設定で一度だけスクリーンショットを撮ってサイズを表示し、その後キャプチャを続行
if (( MEASURE_ONLY == 1 )); then
  if [[ -z "${OUTDIR}" ]]; then
    MEASURE_PATH="$(mktemp -t kindle_measure_XXXXXX).jpg"
  else
    mkdir -p "${OUTDIR}"
    MEASURE_PATH="${OUTDIR}/kindle_measure_$(timestamp).jpg"
  fi
  echo "計測スクショ取得中: ${MEASURE_PATH}"
  if screencapture -x -t jpg -R${X},${Y},${W},${H} "${MEASURE_PATH}"; then
    if stat -f%z "${MEASURE_PATH}" >/dev/null 2>&1; then
      BYTES="$(stat -f%z "${MEASURE_PATH}")"
    else
      BYTES="$(stat -c%s "${MEASURE_PATH}")"
    fi
    HUMAN="$(du -h "${MEASURE_PATH}" | awk '{print $1}')"
    echo "計測結果: 画像サイズ=${W}x${H}, ファイルサイズ=${BYTES} bytes (${HUMAN})"
    echo "計測完了。この領域でキャプチャを開始し、最終ページまで進んだら終了します。"
  else
    echo "エラー: 計測スクショの取得に失敗しました。" >&2
    exit 1
  fi
fi

# 以降のクリックは、Kindleウィンドウ左上(WIN_X, WIN_Y)からの相対オフセットで実行
# クリック1（起動直後のフォーカス用）: +93, +343
CLICK1_X=$((WIN_X + 93))
CLICK1_Y=$((WIN_Y + 343))
# クリック2（リネーム後の復帰用）: +27, +41
CLICK2_X=$((WIN_X + 27))
CLICK2_Y=$((WIN_Y + 41))
# 「キャンセル」ボタン検出に ocr_find を優先的に利用。見つからない場合は右上近辺をフォールバッククリック。
# フォールバック座標（Kindleウィンドウ右上から X:-50, Y:+93）
CANCEL_X=$((WIN_X + WIN_W - 50))
CANCEL_Y=$((WIN_Y + 93))

# キャンセル押下のリトライ管理
CANCEL_MAX_RETRY=10
CANCEL_RETRY_COUNT=0   # 0回目はオフセット0、2回目: -10、以降 -10 ずつ

# 内部状態
prev_hash=""
same_count=0
saved=0
tmp_jpg="$(mktemp -t kindle_cap_XXXXXX).jpg"
tmp_thumb="$(mktemp -t kindle_thumb_XXXXXX)"

cleanup() { rm -f "$tmp_jpg" "$tmp_thumb" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# JPEG画質調整関数
adjust_jpeg_quality() {
  local input="$1"
  local output="$2"
  local quality="$3"
  sips -s format jpeg -s formatOptions "${quality}" "${input}" --out "${output}" >/dev/null 2>&1
}

# デバッグ用: 端末を点滅/ベルで通知
blink_shell() {
  tput flash >/dev/null 2>&1 || printf '\a' >/dev/null 2>&1 || true
}

# 指定座標へ移動してクリック
move_and_click() {
  local x="$1" y="$2"
  echo "[DEBUG] move cursor -> ${x},${y}"
  cliclick m:${x},${y} || true
  blink_shell
  sleep 0.5
  echo "[DEBUG] click at     ${x},${y}"
  cliclick c:${x},${y} || true
}

# ハッシュ計算（高速モード対応）
hash_of_last_capture() {
  if (( FAST_HASH == 1 )); then
    local thumb="${tmp_thumb}.jpg"
    sips -Z ${THUMB_MAX} "$tmp_jpg" --out "$thumb" >/dev/null 2>&1 || cp "$tmp_jpg" "$thumb"
    md5 -q "$thumb"
  else
    md5 -q "$tmp_jpg"
  fi
}

# セッションをループ実行（Ctrl-C で中断）
USER_OUTDIR="$OUTDIR"
session=1
while :; do
  echo "=== セッション ${session} 開始 ==="

  # セッション開始時の画面をOCRで確認し、対象メッセージがあれば即終了（暴走防止）
  # 対象メッセージ: 「選択したフィルターに一致するアイテムがありません」
  tmp_session_png="$(mktemp -t kindle_session_XXXXXX).png"
  echo "[DEBUG][OCR] session-start: capture region x=${X},y=${Y},w=${W},h=${H} -> ${tmp_session_png}"
  if screencapture -x -t png -R${X},${Y},${W},${H} "$tmp_session_png" >/dev/null 2>&1; then
    if [[ -x ./ocr ]]; then
      echo "[DEBUG][OCR] session-start: run ./ocr on ${tmp_session_png} (strict match)"
      # 厳密一致を優先し、念のため部分一致も許容
      if ./ocr "$tmp_session_png" | grep -q '選択したフィルターに一致するアイテムがありません'; then
        echo "OCR検出(セッション開始時): 選択したフィルターに一致するアイテムがありません → 終了します。"
        rm -f "$tmp_session_png" >/dev/null 2>&1 || true
        exit 0
      elif ./ocr "$tmp_session_png" | grep -q 'アイテムがありません'; then
        echo "[DEBUG][OCR] session-start: run ./ocr on ${tmp_session_png} (partial match)"
        echo "OCR検出(セッション開始時・部分一致): 選択したフィルターに一致するアイテムがありません → 終了します。"
        rm -f "$tmp_session_png" >/dev/null 2>&1 || true
        exit 0
      fi
    else
      echo "警告: ./ocr が見つからないためOCRチェックをスキップします。" >&2
    fi
  else
    echo "警告: セッション開始時のスクリーンショット取得に失敗しました。OCRチェックをスキップします。" >&2
  fi
  rm -f "$tmp_session_png" >/dev/null 2>&1 || true

  # セッション開始時: 画面OCRで「キャンセル」を検出したらクリック
  tmp_cancel_png="$(mktemp -t kindle_cancel_XXXXXX).png"
  echo "[DEBUG][OCR] cancel: capture region x=${X},y=${Y},w=${W},h=${H} -> ${tmp_cancel_png}"
  if screencapture -x -t png -R${X},${Y},${W},${H} "$tmp_cancel_png" >/dev/null 2>&1; then
    did_click=0
    # 最大リトライ数を超えたら終了
    if (( CANCEL_RETRY_COUNT >= CANCEL_MAX_RETRY )); then
      echo "キャンセル処理が${CANCEL_MAX_RETRY}回連続で失敗しました。終了します。"
      rm -f "$tmp_cancel_png" >/dev/null 2>&1 || true
      exit 1
    fi
    # 今回適用するY方向オフセット（2回目: -10, 以降 -10 ずつ）
    Y_OFFSET=$(( -10 * CANCEL_RETRY_COUNT ))
    if [[ -x ./ocr_find ]]; then
      echo "[DEBUG][OCR] cancel: run ./ocr_find 'キャンセル' on ${tmp_cancel_png}"
      # ./ocr_find は JSON を返す。matches[0].center.{x,y} を取り、キャプチャ領域の左上 (X,Y) を足して絶対座標に。
      json_out="$(./ocr_find "$tmp_cancel_png" "キャンセル" 2>/dev/null || true)"
      if command -v python3 >/dev/null 2>&1; then
        POS="$(printf "%s" "$json_out" | python3 - <<'PY'
import sys, json
try:
    data = json.load(sys.stdin)
    m = data.get('matches') or []
    if m:
        c = m[0].get('center') or {}
        x = c.get('x'); y = c.get('y')
        if isinstance(x, (int, float)) and isinstance(y, (int, float)):
            print(f"{int(round(x))} {int(round(y))}")
except Exception:
    pass
PY
)"
        read -r REL_CX REL_CY <<< "${POS:-}"
        if [[ -z "${REL_CX:-}" || -z "${REL_CY:-}" ]]; then
          echo "[DEBUG][OCR] cancel: center not found in ocr_find result"
        else
          echo "[DEBUG][OCR] cancel: center parsed REL=${REL_CX},${REL_CY} ABS=$(( X + REL_CX )),$(( Y + REL_CY ))"
        fi
        if [[ -n "${REL_CX:-}" && -n "${REL_CY:-}" ]]; then
          ABS_CX=$(( X + REL_CX ))
          ABS_CY=$(( Y + REL_CY ))
          ADJ_CY=$(( ABS_CY + Y_OFFSET ))
          echo "OCR検出(ocr_find): キャンセル center=${REL_CX},${REL_CY} → click=${ABS_CX},${ADJ_CY} (offsetY=${Y_OFFSET}, try=$((CANCEL_RETRY_COUNT+1))/${CANCEL_MAX_RETRY})"
          move_and_click ${ABS_CX} ${ADJ_CY}
          sleep 0.5
          did_click=1
        fi
      else
        echo "警告: python3 が見つからないため ocr_find の結果を解析できません。フォールバック判定に切替えます。" >&2
      fi
    fi

    if (( did_click == 0 )); then
      # フォールバック: ./ocr が使える場合は検出のみ行い、既定位置をクリック
      if [[ -x ./ocr ]]; then
        echo "[DEBUG][OCR] cancel: run ./ocr on ${tmp_cancel_png}"
        if ./ocr "$tmp_cancel_png" | grep -q 'キャンセル'; then
          # 参考情報として、可能なら ocr_find での中心座標も出力
          EXTRA_INFO=""
          if [[ -x ./ocr_find ]] && command -v python3 >/dev/null 2>&1; then
            echo "[DEBUG][OCR] cancel: run ./ocr_find (for info) 'キャンセル' on ${tmp_cancel_png}"
            jf_out="$(./ocr_find "$tmp_cancel_png" "キャンセル" 2>/dev/null || true)"
            read -r J_CX J_CY <<< "$(printf "%s" "$jf_out" | python3 - <<'PY'
import sys, json
try:
    data = json.load(sys.stdin)
    m = data.get('matches') or []
    if m:
        c = m[0].get('center') or {}
        x = c.get('x'); y = c.get('y')
        if isinstance(x, (int, float)) and isinstance(y, (int, float)):
            print(f"{int(round(x))} {int(round(y))}")
except Exception:
    pass
PY
)"
            if [[ -n "${J_CX:-}" && -n "${J_CY:-}" ]]; then
              EXTRA_INFO=" (ocr_find center=${J_CX},${J_CY} abs=$((X+J_CX)),$((Y+J_CY)))"
              echo "[DEBUG][OCR] cancel: info center REL=${J_CX},${J_CY} ABS=$((X+J_CX)),$((Y+J_CY))"
            fi
          fi
          ADJ_CANCEL_Y=$(( CANCEL_Y + Y_OFFSET ))
          echo "OCR検出(ocr): キャンセル → 既定位置をクリックします${EXTRA_INFO} (click=${CANCEL_X},${ADJ_CANCEL_Y}, offsetY=${Y_OFFSET}, try=$((CANCEL_RETRY_COUNT+1))/${CANCEL_MAX_RETRY})"
          move_and_click ${CANCEL_X} ${ADJ_CANCEL_Y}
          sleep 0.5
          did_click=1
        fi
      else
        echo "警告: ./ocr が見つからないためキャンセル判定をスキップします。" >&2
      fi
    fi

    if (( did_click == 1 )); then
      # キャンセルを処理したらセッション先頭に戻る
      rm -f "$tmp_cancel_png" >/dev/null 2>&1 || true
      CANCEL_RETRY_COUNT=$((CANCEL_RETRY_COUNT + 1))
      echo "キャンセル処理: セッションをリトライします (retry=${CANCEL_RETRY_COUNT}/${CANCEL_MAX_RETRY})"
      continue
    fi
  fi
  rm -f "$tmp_cancel_png" >/dev/null 2>&1 || true

  # ここまで到達 = 今回はキャンセル検出が無かった → リトライカウンタをリセット
  if (( CANCEL_RETRY_COUNT > 0 )); then
    echo "キャンセル検出なし: リトライカウンタをリセットします"
    CANCEL_RETRY_COUNT=0
  fi

  if (( BOOK_MODE == 0 )); then
    # 起動後Kindle書籍クリック この後DLが始まる想定（BASEから +93, +343）
    move_and_click ${CLICK1_X} ${CLICK1_Y}
    sleep 10 
    # 起動後Kindle書籍クリック この後Kindleが開く想定（BASEから +93, +343）
    move_and_click ${CLICK1_X} ${CLICK1_Y}
    sleep 0.5
    # 追加: さらに1秒待機後、ESC を送信　ダイアログを閉じる
    sleep 1
    osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1 || true
  else
    echo "書籍モード: 本が開かれている前提でライブラリ操作をスキップします。"
  fi

  # 出力ディレクトリ（未指定なら毎回タイムスタンプで作成）
  if [[ -z "${USER_OUTDIR}" ]]; then
    OUTDIR="${HOME}/Desktop/KindleCaps_$(timestamp)"
  else
    OUTDIR="${USER_OUTDIR}"
  fi
  mkdir -p "$OUTDIR"
  echo "出力先: $OUTDIR"

  # 状態リセット
  prev_hash=""
  same_count=0
  saved=0

  # キャプチャループ
  while (( saved < MAX_SAVE )); do
    screencapture -x -t jpg -R${X},${Y},${W},${H} "$tmp_jpg" || { echo "screencapture 失敗"; break; }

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
      out="${OUTDIR}/kindle_${saved}_$(timestamp).jpg"
      adjust_jpeg_quality "$tmp_jpg" "$out" "$JPEG_QUALITY"
      echo "[${saved}] 保存: $(basename "$out") (画質: ${JPEG_QUALITY})"
    fi

    # ページ送り（例: 49=スペース, 124=右矢印）
    osascript -e "tell application \"System Events\" to key code ${KEYCODE}" >/dev/null 2>&1 || true

    prev_hash="$cur_hash"
    sleep "$INTERVAL"
  done

  echo "=== 完了: 保存 ${saved} 枚 ==="
  afplay "levelup.mp3" >/dev/null 2>&1 & disown

  if (( MEASURE_ONLY == 1 )); then
    echo "計測モード(-m): 最終ページに到達したため終了します。"
    exit 0
  fi

  if (( BOOK_MODE == 1 )); then
    echo "書籍モード: 1セッションで終了します。"
    exit 0
  fi

  sleep 2
  echo "=== rename実行"
  ./rename.sh

  # リネーム後: ESC → 0.5s 待機 → BASEから +27, +41 をクリック → 1s 待機
  osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1 || true
  sleep 0.5
  move_and_click ${CLICK2_X} ${CLICK2_Y}
  sleep 1

  # トップ画面でリロードさせる
  osascript -e 'tell application "System Events" to keystroke "r" using {command down}' >/dev/null 2>&1 || true
  sleep 5

  # リロード後の画面をOCRで確認し、対象メッセージがあれば終了
  # 対象メッセージ: 「選択したフィルターに一致するアイテムがありません」
  tmp_reload_png="$(mktemp -t kindle_reload_XXXXXX).png"
  echo "[DEBUG][OCR] reload: capture region x=${X},y=${Y},w=${W},h=${H} -> ${tmp_reload_png}"
  if screencapture -x -t png -R${X},${Y},${W},${H} "$tmp_reload_png" >/dev/null 2>&1; then
    if [[ -x ./ocr ]]; then
      echo "[DEBUG][OCR] reload: run ./ocr on ${tmp_reload_png} (strict match)"
      # 厳密一致を優先し、念のため部分一致も許容
      if ./ocr "$tmp_reload_png" | grep -q '選択したフィルターに一致するアイテムがありません'; then
        echo "OCR検出: 選択したフィルターに一致するアイテムがありません → 終了します。"
        rm -f "$tmp_reload_png" >/dev/null 2>&1 || true
        exit 0
      elif ./ocr "$tmp_reload_png" | grep -q 'アイテムがありません'; then
        echo "[DEBUG][OCR] reload: run ./ocr on ${tmp_reload_png} (partial match)"
        echo "OCR検出(部分一致): 選択したフィルターに一致するアイテムがありません → 終了します。"
        rm -f "$tmp_reload_png" >/dev/null 2>&1 || true
        exit 0
      fi
    else
      echo "警告: ./ocr が見つからないためOCRチェックをスキップします。" >&2
    fi
  else
    echo "警告: リロード後のスクリーンショット取得に失敗しました。OCRチェックをスキップします。" >&2
  fi
  rm -f "$tmp_reload_png" >/dev/null 2>&1 || true

  echo "=== 次セッション準備完了（Ctrl-Cで終了）==="
  session=$((session + 1))
done
