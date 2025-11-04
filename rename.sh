#!/bin/bash
# rename.sh
# 目的: 指定した複数のベースディレクトリ配下の KindleCaps_* ディレクトリを順に処理し、
#       同じディレクトリ内の gemi.py を呼び出してリネーム等の処理を行う。
#       引数が与えられない場合はデフォルトで /Users/haruhisa/Desktop を使用する。

# デフォルトのベースパス
DEFAULT_PATH="/Users/haruhisa/Desktop"

# 引数処理: ドライラン対応 (-n/--dry-run)
DRYRUN=0
if [ "$1" = "-n" ] || [ "$1" = "--dry-run" ]; then
    DRYRUN=1
    shift
fi

# 引数で指定されたベースディレクトリを取得。未指定ならデフォルトを使う
if [ $# -eq 0 ]; then
    BASE_PATHS=("$DEFAULT_PATH")
    echo "引数が指定されていません。デフォルトパスを使用します: $DEFAULT_PATH"
else
    BASE_PATHS=("$@")
fi

# gemi.py スクリプトの絶対パスを取得（先に解決しておく）
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
GEMI_PY="$SCRIPT_DIR/gemi.py"

# gemi.py が存在するか確認
if [ ! -f "$GEMI_PY" ]; then
    echo "エラー: gemi.py が見つかりません: $GEMI_PY"
    exit 1
fi

if [ "$DRYRUN" = 1 ]; then
    echo "[DRY-RUN] 有効: 破壊的変更は行いません。プロンプト/出力を表示します。"
fi

total_count=0
total_processed=0
overall_status=0
gemi_path_printed=0

process_base_path() {
    local BASE_PATH="$1"

    # ベースパスが存在するか確認
    if [ ! -d "$BASE_PATH" ]; then
        echo "エラー: ディレクトリが見つかりません: $BASE_PATH"
        return 1
    fi

    local BASE_NAME
    BASE_NAME=$(basename "$BASE_PATH")

    shopt -s nullglob
    local one_dir_files=("$BASE_PATH"/kindle_*.jpg)
    shopt -u nullglob

    # kindle_*.jpg が存在するなら、そのディレクトリ単体を対象に再実行する
    if [ ${#one_dir_files[@]} -gt 0 ] || [[ "$BASE_NAME" == KindleCaps_* ]]; then
        echo "単一ディレクトリを処理: $BASE_PATH"

        local file_count=${#one_dir_files[@]}
        total_count=$((total_count + 1))

        if [ "$file_count" -le 5 ]; then
            if [[ "$BASE_NAME" == KindleCaps_* ]]; then
                echo "[1] ファイル数が5以下のため削除対象: $BASE_PATH (${file_count} files)"
                if [ "$DRYRUN" = 1 ]; then
                    echo "[DRY-RUN] rm -rf -- '$BASE_PATH'"
                else
                    case "$BASE_PATH" in
                        */KindleCaps_*) rm -rf -- "$BASE_PATH" ;;
                        *) echo "警告: 想定外のパスのため削除をスキップ: $BASE_PATH" ;;
                    esac
                fi
            else
                echo "[1] ファイル数が5以下のためスキップ: $BASE_PATH (${file_count} files)"
            fi
            echo "----------------------------------------"
            return 0
        fi

        local PY_ARGS=()
        if [ "$DRYRUN" = 1 ]; then
            PY_ARGS+=(--dry-run)
        fi

        if DRY_RUN=$DRYRUN python "$GEMI_PY" "${PY_ARGS[@]}" "$BASE_PATH"; then
            total_processed=$((total_processed + 1))
            echo "----------------------------------------"
            if [ "$DRYRUN" = 1 ]; then
                echo "処理完了(ドライラン): 1/1 個のディレクトリ"
            else
                echo "処理完了: 1/1 個のディレクトリ"
            fi
            return 0
        else
            echo "----------------------------------------"
            echo "処理失敗: $BASE_PATH"
            return 1
        fi
    fi

    if [ "$gemi_path_printed" -eq 0 ]; then
        echo "gemi.py のパス: $GEMI_PY"
        gemi_path_printed=1
    fi

    echo "検索中: $BASE_PATH 内の KindleCaps_* ディレクトリ"

    local count=0
    local processed=0
    local had_error=0

    local OLD_PWD
    OLD_PWD=$(pwd)
    cd "$BASE_PATH" || return 1

    shopt -s nullglob
    local dir
    for dir in KindleCaps_*/; do
        if [ -d "$dir" ]; then
            count=$((count + 1))
            local full_path="$BASE_PATH/${dir%/}"
            echo "[$count] 処理中: $full_path"

            local files=("$full_path"/kindle_*.jpg)
            local file_count=${#files[@]}
            if [ "$file_count" -le 5 ]; then
                echo "[$count] ファイル数が5以下のため削除対象: $full_path (${file_count} files)"
                if [ "$DRYRUN" = 1 ]; then
                    echo "[DRY-RUN] rm -rf -- '$full_path'"
                else
                    case "$full_path" in
                        "$BASE_PATH"/KindleCaps_*)
                            rm -rf -- "$full_path"
                            ;;
                        *)
                            echo "警告: 想定外のパスのため削除をスキップ: $full_path"
                            ;;
                    esac
                fi
                echo "----------------------------------------"
                continue
            fi

            local PY_ARGS=()
            if [ "$DRYRUN" = 1 ]; then
                PY_ARGS+=(--dry-run)
            fi

            if DRY_RUN=$DRYRUN python "$GEMI_PY" "${PY_ARGS[@]}" "$full_path"; then
                processed=$((processed + 1))
                echo "----------------------------------------"
            else
                echo "[$count] 処理失敗: $full_path"
                echo "----------------------------------------"
                had_error=1
            fi
        fi
    done
    shopt -u nullglob

    cd "$OLD_PWD" || return 1

    if [ $count -eq 0 ]; then
        echo "KindleCaps_* のディレクトリが見つかりません"
    else
        echo "処理完了: $processed/$count 個のディレクトリ"
    fi

    total_count=$((total_count + count))
    total_processed=$((total_processed + processed))

    if [ $had_error -eq 1 ]; then
        return 1
    fi
    return 0
}

for BASE_PATH in "${BASE_PATHS[@]}"; do
    echo "========================================"
    echo "ターゲット: $BASE_PATH"
    if ! process_base_path "$BASE_PATH"; then
        overall_status=1
    fi
done

if [ ${#BASE_PATHS[@]} -gt 1 ]; then
    echo "========================================"
    echo "総合結果: $total_processed/$total_count 個のディレクトリを処理しました"
fi

exit $overall_status
