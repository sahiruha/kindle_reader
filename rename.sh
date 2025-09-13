#!/bin/bash
# rename.sh
# 目的: 指定したベースディレクトリ配下の KindleCaps_* ディレクトリを順に処理し、
#       同じディレクトリ内の gemi.py を呼び出してリネーム等の処理を行う。
#       引数が与えられない場合はデフォルトで /Users/haruhisa/Desktop を使用する。

# デフォルトのベースパス
DEFAULT_PATH="/Users/haruhisa/Desktop"

# 引数で指定されたベースディレクトリを取得。未指定ならデフォルトを使う
if [ -z "$1" ]; then
    BASE_PATH="$DEFAULT_PATH"
    echo "引数が指定されていません。デフォルトパスを使用します: $BASE_PATH"
else
    BASE_PATH="$1"
fi

# ベースパスが存在するか確認
if [ ! -d "$BASE_PATH" ]; then
    echo "エラー: ディレクトリが見つかりません: $BASE_PATH"
    exit 1
fi

# gemi.py スクリプトの絶対パスを取得
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
GEMI_PY="$SCRIPT_DIR/gemi.py"

# gemi.py が存在するか確認
if [ ! -f "$GEMI_PY" ]; then
    echo "エラー: gemi.py が見つかりません: $GEMI_PY"
    exit 1
fi

echo "gemi.py のパス: $GEMI_PY"

# カウンターの初期化
count=0
processed=0

# KindleCaps_ で始まるすべてのディレクトリを検索
echo "検索中: $BASE_PATH 内の KindleCaps_* ディレクトリ"

# 一時的にカレントディレクトリを変更
OLD_PWD=$(pwd)
cd "$BASE_PATH" || exit 1

# KindleCaps_* ディレクトリをループ処理
shopt -s nullglob
for dir in KindleCaps_*/; do
    if [ -d "$dir" ]; then
        count=$((count + 1))
        # ディレクトリ名が相対パスの場合もフルパスに変換
        full_path="$BASE_PATH/${dir%/}"
        echo "[$count] 処理中: $full_path"
        if python "$GEMI_PY" "$full_path"; then
            processed=$((processed + 1))
            echo "----------------------------------------"
        else
            echo "[$count] 処理失敗: $full_path"
            echo "----------------------------------------"
        fi
    fi
done
shopt -u nullglob

# 元のディレクトリに戻る
cd "$OLD_PWD" || exit 1

if [ $count -eq 0 ]; then
    echo "KindleCaps_* のディレクトリが見つかりません"
    exit 0
fi

echo "処理完了: $processed/$count 個のディレクトリ"
