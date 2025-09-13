#!/bin/bash

echo "=== Kindle自動スクリーンショット開始 ==="

# Amazon Kindleを起動
echo "Kindleを起動中..."
open -a "Amazon Kindle"
sleep 5

# 最前面に
osascript -e 'tell application "System Events" to tell process "Amazon Kindle" to set frontmost to true'
sleep 2

# Kindleウィンドウの座標（あなたの環境に合わせて調整）
# 65, 344, 1569, 1509
x=65
y=344
width=1569
height=1509

echo "ウィンドウ座標: ${x},${y} サイズ: ${width}×${height}"

# スクリーンショットを撮影（例：30ページ分）
for i in {1..310}
do
    # 座標指定で直接キャプチャ（クリック不要！）
    filename="kindle_page_$(date +%Y%m%d_%H%M%S)_${i}.png"
    screencapture -R${x},${y},${width},${height} ~/Desktop/"$filename"
    
    echo "[$i] スクリーンショット保存: $filename"
    
    # スペースキーでページ送り
    osascript -e 'tell application "System Events" to key code 49'
    sleep 2
done

echo "=== 完了 ==="
