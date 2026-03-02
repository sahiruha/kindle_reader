# gemi.py プログラムフロー

## 初期化
- `.env` を読み込み、環境変数から `DRY_RUN` フラグを設定。
- `DRY_RUN=1` に設定されている場合は `_debug()` を通じてデバッグ出力のみ行う。

## エントリーポイント `main()`
1. コマンドライン引数を取得。
2. `--dry-run` / `-n` が先頭にある場合はドライランモードに切り替え、以降の引数を対象ディレクトリとみなす。
3. 対象ディレクトリが指定されていない場合は使い方を表示して終了。
4. `rename_directory_with_book_title()` を呼び出し、正常終了なら処理結果のパスを表示（ドライラン時はその旨を付記）。
5. 例外が発生した場合はメッセージを表示して終了コード 1 を返す。

## `rename_directory_with_book_title()` の流れ
1. 対象ディレクトリ内の `kindle_*.jpg` を `_iter_kindle_files_sorted()` で列挙。
   - ファイル数が 5 枚以下なら安全策として何もせず終了。
2. `find_latest_kindle_file()` で最もページ番号が大きいファイル（最新ページ）を特定。
3. 指定ファイルに対して `run_ocr()` を実行し、OCR テキストを取得。
4. `extract_book_title_local()` でローカル LLM（OLLAMA API）へ先頭 10 行を渡し、書籍タイトルを抽出。
   - 抽出結果が空の場合は例外を送出。
5. `sanitize_filename()` で抽出タイトルからファイル名に使えない文字を除去。
6. 親ディレクトリ配下に新しいディレクトリパスを組み立て、以下のいずれかを実行。
   - **同名ディレクトリが存在しない場合**: `os.rename()` でディレクトリをリネーム（ドライラン時はログ出力のみ）。
   - **同名ディレクトリが存在する場合**:
     1. 既存ディレクトリの最大ページ番号を `_max_page_in_dir()` で取得。
     2. `_merge_kindles_append()` で対象ディレクトリの画像を既存ディレクトリへ移動し、ページ番号を継続。
        - ページ番号が衝突する場合は空き番号が見つかるまでインクリメント。
     3. 移動元ディレクトリが空になったら `_cleanup_empty_dir()` で不要ファイルを削除しつつディレクトリを削除。
7. 新しい（もしくは統合先の）ディレクトリパスを返却。

## 補助関数の役割
- `_resolve_ocr_command()`
  - `OCR_CMD` 環境変数、スクリプト隣接の `ocr`、カレントディレクトリの `./ocr`、PATH 上の `ocr` の順で OCR 実行バイナリを決定。
- `run_ocr(image_path, mode, langs)`
  - 決定したコマンドを `subprocess.run()` で起動し、OCR 結果を文字列で返す。
- `extract_book_title_local(ocr_text, model)`
  - OCR テキストの先頭 10 行を LLM に渡し、`<<TITLE>>...<<END>>` フォーマットを解析／緩和処理でタイトルを抽出。
- `_iter_kindle_files_sorted(dpath)`
  - `kindle_{page}_{date}_{time}.jpg` 形式のファイルを (page, date, time) で安定ソート。
- `_merge_kindles_append(src_dir, dst_dir, start_page)`
  - 連番を維持しながら画像を移動し、移動枚数を返す。
- `_cleanup_empty_dir(dpath)`
  - `.DS_Store` を削除し、残りファイルが無ければディレクトリを削除。

## 例外処理
- 各ステップで例外が発生した場合はメッセージを標準出力に表示し、`rename_directory_with_book_title()` は再送出、`main()` が終了コード 1 を返す。
- OCR コマンド未検出や LLM 応答の異常など、想定される失敗には個別の例外メッセージを用意している。
