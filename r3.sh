#!/bin/bash

echo "=== Kindle自動スクリーンショット開始 ==="

# Amazon Kindleを起動
echo "Kindleを起動中..."
open -a "Amazon Kindle"
sleep 5  # 起動待ち

# 最前面に持ってくる
echo "Kindleを最前面に..."
osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to set frontmost to true'
sleep 2

# スクリーンショットを撮影（例：20ページ分）
for i in {1..20}
do
    # ウィンドウのスクリーンショット
    filename="kindle_page_$(date +%Y%m%d_%H%M%S)_${i}.png"
    screencapture -w ~/Desktop/"$filename"
    echo "[$i] スクリーンショット保存: $filename"

    # スペースキーでページ送り
    osascript -e 'tell application "System Events" to key code 49'
    sleep 2
done

echo "=== 完了 ==="
