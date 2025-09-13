# Kindleウィンドウの位置とサイズを取得
open -a "Amazon Kindle"
sleep 5
osascript -e 'tell application "System Events" to tell process "Amazon Kindle"
    get {position, size} of window 1
end tell'
