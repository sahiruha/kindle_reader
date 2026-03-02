# リポジトリガイドライン
、ocr_findで検出した位置もだして　キャンセルを押しても
▌先に進まなかったときには、2回目のときには、y方向を-10してクリックして、次のとき
▌には、更に-10してください。10回繰り返してだめなときには、そこでgb.sh  プログラ
▌ウを終了させてください。
## プロジェクト構成
- スクリプト: リポジトリ直下に Python/シェル (`create_pdf.py`, `gemi.py`, `gb.sh`, `rename.sh`) を配置。
- アセット: フォント (`NotoSansJP-*.ttf`)、画像 (`*.png`)、効果音 (`levelup.mp3`)。
- 環境: API などは `.env`/`.envrc` に設定。`venv/` はローカル用で共有前提にしない。

## 開発・実行・ビルド
- 依存関係 (Python 3.10+):
  - `pip install -U img2pdf pillow google-generativeai python-dotenv`
- Kindle キャプチャ (macOS):
  - `./gb.sh -o ~/Desktop/KindleCaps_YYYYMMDD`  指定領域を連続保存（`kindle_<n>_YYYYMMDD_HHMMSS.jpg`）。
- 書籍タイトルでディレクトリ名を整形:
  - `./rename.sh /path/to/Desktop`  各 `KindleCaps_*` を `gemi.py` でリネーム。
- PDF 生成:
  - 個別: `python create_pdf.py /path/to/BookDir`
  - 結合: `python create_pdf.py --merge /path/to/out.pdf /path/BookDir1 /path/BookDir2`

## 設定とセキュリティ
- `gemi.py` 用に `.env` へ `GOOGLE_AI_API_KEY` を設定（Gemini でタイトル抽出）。秘匿情報はコミットしない。例:
  - `GOOGLE_AI_API_KEY=xxxxxxxx`
- 大容量バイナリは必要最小限に。新規追加は要理由。

## コーディングスタイル・命名
- Python: 4 スペースインデント、UTF‑8、関数/変数は `snake_case`、クラスは `CapWords`。
- エントリポイントは `if __name__ == "__main__":` で保護し、使い方を明示。
- 画像ファイル命名: `kindle_<page>_YYYYMMDD_HHMMSS.jpg`（ソート前提）。

## テスト方針
- 公式テストは未整備。スモークテストを実施:
  - `create_pdf.py` を少数画像（3–5枚）で実行し PDF を確認。
  - `gemi.py` は `.env` 設定を確認し、ローカル検証では API 呼び出しのモックを検討。
- 追加する場合は `pytest` を `tests/` 配下に、フィクスチャは軽量に。

## コミット/PR ルール
- コミットは簡潔な命令形・スコープ付き。例:
  - `feat(pdf): add merge output option`
  - `fix(capture): correct window trim calculation`
- PR は目的、変更点、再現手順、ビフォー/アフター（画像や出力）、関連 Issue を記載。

## やり取りルール
すべて日本語で
