#!/bin/bash

# 10ページ分自動でスクリーンショットを撮る例
for i in {1..10}
do
    # Kindleを前面に持ってくる
    osascript -e 'tell application "Kindle" to activate'
    sleep 1

    # スクリーンショットを撮る
    screencapture -w ~/Desktop/kindle_page_$(date +%s).png
    echo "Screenshot taken: $i"

    # 次のページへ（スペースキー）
    osascript -e 'tell application "System Events" to key code 49'
    sleep 2  # ページ送り待機
done
