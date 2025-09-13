#!/bin/bash

echo "=== Kindle自動スクリーンショット開始 ==="

# Amazon Kindleを起動
echo "Kindleを起動中..."
open -a "Amazon Kindle"
sleep 5

# 最前面に持ってきて、ウィンドウをクリックして選択
echo "Kindleを最前面にし、ウィンドウを選択中..."
osascript -e 'tell application "System Events" to tell process "Amazon Kindle"
    set frontmost to true
    delay 1
    click window 1
end tell'
sleep 2

# スクリーンショットを撮影
for i in {1..20}
do
    filename="kindle_page_$(date +%Y%m%d_%H%M%S)_${i}.png"
    screencapture -w ~/Desktop/"$filename"
    echo "[$i] スクリーンショット保存: $filename"

    # スペースキーでページ送り
    osascript -e 'tell application "System Events" to key code 49'
    sleep 2
done

echo "=== 完了 ==="
