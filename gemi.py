import os
import sys
import tempfile
from dotenv import load_dotenv
import re
import shutil
import subprocess
import shlex
import requests

try:
    from PIL import Image
    try:
        _RESAMPLE_LANCZOS = Image.Resampling.LANCZOS  # Pillow>=10
    except AttributeError:  # Pillow<10 fallback
        _RESAMPLE_LANCZOS = Image.LANCZOS
except ImportError:  # Pillow が無い場合は後続で検知
    Image = None  # type: ignore[assignment]
    _RESAMPLE_LANCZOS = None  # type: ignore[assignment]

# 1. 環境変数の読み込み（ローカル実行向け）
load_dotenv()

# ドライラン指定（環境変数 or 引数）
DRY_RUN = os.getenv("DRY_RUN", "0") == "1"
RECOMMENDATION_BANNER_PHRASE = "この本をおすすめします"
_CROP_CENTER_WIDTH = 553
_CROP_TOP = 100

def _debug(msg: str):
    if DRY_RUN:
        print(f"[DRY-RUN] {msg}")

def find_latest_kindle_file(directory_path):
    """ディレクトリ内から kindle_nn の形式でnnが最大のファイルを探す"""
    if not os.path.exists(directory_path):
        raise FileNotFoundError(f"ディレクトリが見つかりません: {directory_path}")
    
    kindle_files = []
    for filename in os.listdir(directory_path):
        # kindle_nn の形式にマッチするファイルを探す
        match = re.match(r'^kindle_(\d+)_\d+_\d+', filename)  # 拡張子を考慮しない
        if match:
            number = int(match.group(1))
            kindle_files.append((number, filename))
    
    if not kindle_files:
        raise FileNotFoundError(f"ディレクトリ内に kindle_nn 形式のファイルが見つかりません: {directory_path}")
    
    # nnが最大のファイルを返す
    latest_file = max(kindle_files, key=lambda x: x[0])
    return latest_file[1]

def _resolve_ocr_command() -> list[str]:
    """OCRコマンドの解決順:
    1) 環境変数 OCR_CMD
    2) スクリプト隣接の ocr
    3) カレントディレクトリの ./ocr
    4) PATH 上の ocr
    戻り値はコマンドと引数のリスト（ベース部分）。
    """
    env = os.getenv("OCR_CMD")
    if env:
        parts = shlex.split(env)
        exe = parts[0]
        if ("/" in exe and os.path.exists(exe)) or \
           ("/" not in exe):
            return parts

    script_dir = os.path.dirname(os.path.abspath(__file__))
    candidates = [
        os.path.join(script_dir, "ocr"),
        os.path.join(os.getcwd(), "ocr"),
        "ocr",
    ]
    for c in candidates:
        if "/" in c:
            if os.path.exists(c) and os.access(c, os.X_OK):
                return [c]
        else:
            # コマンド名のみなら PATH に任せる
            return [c]
    raise FileNotFoundError("OCR 実行ファイルが見つかりません。OCR_CMD を指定するか、ocr を用意してください。")


def run_ocr(image_path: str, mode: str = "auto", langs: str = "ja-JP,en-US") -> str:
    """OCRを実行し、テキストを返す。`ocr.swift` ビルド済みを想定。"""
    base = _resolve_ocr_command()
    cmd = base + [image_path, langs, f"--mode={mode}"]
    _debug(f"OCRコマンド: {' '.join(shlex.quote(c) for c in cmd)}")
    try:
        res = subprocess.run(cmd, check=True, capture_output=True, text=True)
        out = (res.stdout or "").strip()
        preview = out[:400] + ("…" if len(out) > 400 else "")
        _debug(f"OCR結果(先頭400文字):\n{preview}")
        return out
    except subprocess.CalledProcessError as e:
        err = (e.stderr or "").strip()
        raise RuntimeError(f"OCRの実行に失敗しました: {err}")


def _crop_recommendation_title_region(image_path: str) -> str | None:
    """おすすめ促進バナーが出た場合に、タイトルが表示される領域を切り出して一時ファイルで返す。"""
    if Image is None:
        print("警告: Pillow がインポートできないためタイトル領域の切り出しをスキップします。")
        return None
    try:
        with Image.open(image_path) as img:
            width, height = img.size
            crop_width = min(_CROP_CENTER_WIDTH, width)
            left = max((width - crop_width) // 2, 0)
            right = min(left + crop_width, width)
            top = min(max(_CROP_TOP, 0), height)
            bottom = height
            if right <= left or bottom <= top:
                print("警告: 指定の切り出し領域が画像と交差しません。")
                return None
            cropped = img.crop((left, top, right, bottom)).convert("RGB")
            # OCR 精度向上のため 2 倍に拡大
            if _RESAMPLE_LANCZOS is not None:
                cropped = cropped.resize((cropped.width * 2, cropped.height * 2), _RESAMPLE_LANCZOS)
            tmp = tempfile.NamedTemporaryFile(delete=False, suffix=".png")
            tmp_path = tmp.name
            tmp.close()
            cropped.save(tmp_path, format="PNG")
            return tmp_path
    except Exception as exc:
        print(f"警告: タイトル領域の切り出しに失敗しました: {exc}")
        return None


def _extract_recommendation_banner_title(image_path: str) -> str | None:
    """おすすめバナー時にタイトル領域を再OCRしてタイトル候補を取得する。"""
    tmp_path = _crop_recommendation_title_region(image_path)
    if not tmp_path:
        return None
    try:
        cropped_text = run_ocr(tmp_path, mode="auto", langs="ja-JP,en-US")
    finally:
        try:
            os.remove(tmp_path)
        except Exception:
            pass
    cropped_text = (cropped_text or "").strip()
    if not cropped_text:
        return None
    # OCR で得られた全行を結合してタイトル候補とする
    joined = "".join(line.strip() for line in cropped_text.splitlines())
    if not joined:
        return None
    idx = joined.find("総合評価")
    if idx != -1:
        joined = joined[:idx].strip()
    return joined


def _first_n_lines(text: str, n: int = 3) -> str:
    lines = (text or "").splitlines()
    return "\n".join(lines[:n])


def extract_book_title_local(ocr_text: str, model: str | None = None) -> str:
    """ローカルLLM（Ollama REST API）でタイトルのみを抽出。"""
    model_name = model or os.getenv("OLLAMA_MODEL", "gpt-oss:20b")
    host = os.getenv("OLLAMA_HOST", "http://localhost:11434").rstrip("/")
    url = f"{host}/api/generate"
    # LLMへはOCRテキストの先頭10行のみ渡す
    ocr_head = _first_n_lines(ocr_text, 10)
    _debug(f"LLMに渡すOCR(先頭10行):\n{ocr_head}")
    # 厳格な出力フォーマットを指定（<<TITLE>>...<<END>> のみ）
    prompt = (
        "あなたは書籍タイトル抽出器です。"
        "タイトルを抽出して１行でアウトプットして"
        "--- OCR ---\n" + ocr_head + "\n---\n"
    )

    payload = {"model": model_name, "prompt": prompt, "stream": False}
    _debug(f"LLM API: POST {url}")
    _debug(f"LLMモデル: {model_name}")
    _debug(f"LLMプロンプト:\n----- PROMPT BEGIN -----\n{prompt}\n----- PROMPT END -----")

    try:
        resp = requests.post(url, json=payload, timeout=(5, 120))
    except requests.exceptions.RequestException as e:
        raise RuntimeError(f"Ollama APIへの接続に失敗しました: {e}")

    if resp.status_code != 200:
        body = resp.text[:500]
        raise RuntimeError(f"Ollama APIエラー: HTTP {resp.status_code} / {body}")

    try:
        data = resp.json()
    except Exception:
        raise RuntimeError("Ollama API応答のJSON解析に失敗しました")

    if isinstance(data, dict) and data.get("error"):
        raise RuntimeError(f"Ollama APIエラー: {data['error']}")

    raw = (data.get("response") if isinstance(data, dict) else "") or ""
    raw = raw.strip()

    # まずはフォーマットに従って抽出
    title = _parse_title_from_response(raw)
    # 従っていない場合のフォールバック正規化
    if not title:
        title = _normalize_loose_title(raw)

    title = title.replace("\r", "").replace("\n", "").strip().strip('\"\'')
    _debug(f"LLM出力(正規化後): {title}")
    return title


def _parse_title_from_response(text: str) -> str:
    """<<TITLE>>...<<END>> の間を抽出して返す。なければ空文字。"""
    import re as _re
    m = _re.search(r"<<TITLE>>\s*(.*?)\s*<<END>>", text, _re.DOTALL)
    return m.group(1).strip() if m else ""


def _normalize_loose_title(text: str) -> str:
    """プロンプト無視時の緩い抽出: 1行目を基準に日本語の言い回しを除去。"""
    t = (text or "").strip()
    # よくある前置き除去
    for key in ["タイトルは", "タイトル:", "題名は", "題名:", "書名は", "書名:", "Title:"]:
        if t.startswith(key):
            t = t[len(key):].strip()
            break
    # 日本語の定型終止を除去
    for tail in ["です。", "です", "になります。", "になります", "。"]:
        if t.endswith(tail):
            t = t[: -len(tail)].strip()
            break
    # 先頭行のみ採用
    t = t.splitlines()[0].strip()
    # 囲み記号の除去
    for ql, qr in [("「", "」"), ("『", "』"), ("“", "”"), ("'", "'"), ('"', '"')]:
        if t.startswith(ql) and t.endswith(qr) and len(t) >= 2:
            t = t[1:-1].strip()
    # LLMの思考痕跡っぽい語の除去（先頭/末尾）
    for noise in ["_think_", "think_", "_THINK_", "THINK_"]:
        t = t.removeprefix(noise).removesuffix(noise).strip()
    return t

def sanitize_filename(title):
    """ファイル名に使えない文字を置換"""
    # Windowsで使えない文字: \ / : * ? " < > |
    invalid_chars = ['\\', '/', ':', '*', '?', '"', '<', '>', '|']
    for char in invalid_chars:
        title = title.replace(char, '_')
    # 先頭と末尾の空白を削除
    return title.strip()


def extract_title_from_image(image_path: str) -> tuple[str, bool]:
    """単一画像からタイトルを抽出して返す。戻り値は (タイトル, バナー再OCR使用有無)。"""
    ocr_text = run_ocr(image_path, mode="auto", langs="ja-JP,en-US")
    book_title: str | None = None
    used_banner_title = False
    if RECOMMENDATION_BANNER_PHRASE in ocr_text:
        print("情報: 「この本をおすすめします」バナーを検出したためタイトル領域を再OCRします。")
        banner_title = _extract_recommendation_banner_title(image_path)
        if banner_title:
            book_title = banner_title
            used_banner_title = True
        else:
            print("警告: タイトル領域の再OCRに失敗したため従来ロジックを使用します。")
    if not book_title:
        book_title = extract_book_title_local(ocr_text)
    if not book_title:
        raise ValueError("書籍タイトルを抽出できませんでした")
    return book_title, used_banner_title


def rename_directory_with_book_title(directory_path):
    """ディレクトリ内の最新kindleファイルからタイトルを抽出し、ディレクトリをリネーム"""
    try:
        # 暴走防止: kindle_* の枚数が5以下なら何もしないで終了
        files_in_dir = _iter_kindle_files_sorted(directory_path)
        if len(files_in_dir) <= 5:
            print(f"情報: ファイル数が{len(files_in_dir)}件（≦5）のため処理を終了します: {os.path.abspath(directory_path)}")
            return os.path.abspath(directory_path)

        # 最新のkindleファイルを探す
        latest_file = find_latest_kindle_file(directory_path)
        image_path = os.path.join(directory_path, latest_file)
        print(f"処理対象ファイル: {latest_file}")
        
        # OCR -> タイトル抽出
        book_title, used_banner_title = extract_title_from_image(image_path)
        if used_banner_title:
            print(f"抽出されたタイトル(再OCR): {book_title}")
        else:
            print(f"抽出されたタイトル: {book_title}")

        if not book_title:
            raise ValueError("書籍タイトルを抽出できませんでした")
        
        # ファイル名に使えない文字を置換
        safe_title = sanitize_filename(book_title)
        
        # 親ディレクトリパスを取得
        parent_dir = os.path.dirname(os.path.abspath(directory_path))  # 絶対パスを使用
        # 新しいディレクトリ名
        new_directory_path = os.path.join(parent_dir, safe_title)
        
        # 元のディレクトリパス（絶対パス）
        original_directory_path = os.path.abspath(directory_path)
        
        # 既に同じ名前のディレクトリが存在する場合は、内容をマージして連番を継続する
        if os.path.exists(new_directory_path):
            print(f"警告: ディレクトリ '{safe_title}' は既に存在します")

            # 既存ディレクトリの最大ページ番号を取得
            max_page = _max_page_in_dir(new_directory_path)
            next_page = max_page + 1

            if DRY_RUN:
                will_move = len(_iter_kindle_files_sorted(directory_path))
                _debug(f"既存へ追記予定: {will_move} 枚を {safe_title} に移動 (次ページ開始: {next_page})")
                # 実行はせず、予定の新パスを返す
                return new_directory_path

            moved = _merge_kindles_append(directory_path, new_directory_path, start_page=next_page)

            # 元ディレクトリの掃除（空なら削除）
            try:
                _cleanup_empty_dir(directory_path)
            except Exception:
                pass

            print(f"既存へ追記: {moved} 枚を {safe_title} に移動")
            return new_directory_path
        
        # ディレクトリ名を変更
        if DRY_RUN:
            _debug(f"ディレクトリ名変更予定: '{original_directory_path}' -> '{new_directory_path}'")
        else:
            os.rename(original_directory_path, new_directory_path)
            print(f"ディレクトリを '{safe_title}' にリネームしました")

        return new_directory_path
        
    except Exception as e:
        print(f"エラーが発生しました: {str(e)}")
        raise


# ===== 付随ユーティリティ =====
_name_re = re.compile(r'^(?i:kindle)_(\d+)_(\d{8})_(\d{6})\.(jpg|jpeg)$', re.IGNORECASE)

def _iter_kindle_files_sorted(dpath):
    """kindle_*.jpg を (page, date, time) で安定ソートして返す"""
    entries = []
    try:
        for name in os.listdir(dpath):
            m = _name_re.match(name)
            if not m:
                continue
            page = int(m.group(1))
            date = m.group(2)
            time = m.group(3)
            entries.append((page, date, time, name))
    except FileNotFoundError:
        return []
    entries.sort(key=lambda x: (x[0], x[1], x[2], x[3]))
    return entries

def _max_page_in_dir(dpath):
    max_page = 0
    for page, _d, _t, _n in _iter_kindle_files_sorted(dpath):
        if page > max_page:
            max_page = page
    return max_page

def _merge_kindles_append(src_dir, dst_dir, start_page=1):
    """src の kindle_*.jpg を dst へページ連番を継続して移動。移動枚数を返す。"""
    files = _iter_kindle_files_sorted(src_dir)
    page = start_page
    moved = 0
    for _p, date, time, name in files:
        src_path = os.path.join(src_dir, name)
        ext = os.path.splitext(name)[1]  # .jpg / .jpeg 保持
        new_name = f"kindle_{page}_{date}_{time}{ext}"
        dst_path = os.path.join(dst_dir, new_name)
        # 念のためユニーク化
        while os.path.exists(dst_path):
            page += 1
            new_name = f"kindle_{page}_{date}_{time}{ext}"
            dst_path = os.path.join(dst_dir, new_name)
        shutil.move(src_path, dst_path)
        page += 1
        moved += 1
    return moved

def _cleanup_empty_dir(dpath):
    # .DS_Store 等があれば削除を試み、空になったらrmdir
    for name in ('.DS_Store',):
        try:
            os.remove(os.path.join(dpath, name))
        except Exception:
            pass
    # 空なら削除
    if not os.listdir(dpath):
        os.rmdir(dpath)

def main():
    # 引数処理
    args = [a for a in sys.argv[1:]]
    global DRY_RUN
    if args and args[0] in ("--dry-run", "-n"):
        DRY_RUN = True
        args = args[1:]
    # 第1引数からターゲットパスを取得
    if len(args) < 1:
        print("使用方法: python gemi.py [--dry-run|-n] <ディレクトリまたはPNGファイル>")
        sys.exit(1)
    target_path = args[0]

    if os.path.isfile(target_path):
        ext = os.path.splitext(target_path)[1].lower()
        if ext in (".png", ".jpg", ".jpeg"):
            try:
                book_title, used_banner_title = extract_title_from_image(target_path)
                if used_banner_title:
                    print(f"抽出されたタイトル(再OCR): {book_title}")
                else:
                    print(f"抽出されたタイトル: {book_title}")
                return 0
            except Exception as e:
                print(f"タイトル抽出に失敗しました: {e}")
                return 1
        else:
            print(f"サポートされていないファイル拡張子です: {ext}")
            return 1

    try:
        new_path = rename_directory_with_book_title(target_path)
        if DRY_RUN:
            print(f"処理完了(ドライラン): {new_path}")
        else:
            print(f"処理完了: {new_path}")
        return 0
    except Exception as e:
        print(f"処理に失敗しました: {str(e)}")
        return 1

if __name__ == "__main__":
    sys.exit(main())
