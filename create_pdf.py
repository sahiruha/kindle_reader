#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
目的:
  複数ディレクトリ内の kindle_* (既に JPG であることを想定) をソートして
  PDF を出力する。bash スクリプトの挙動に合わせる:
    - 個別PDFモード: 各ディレクトリごとに <realpath(dir)>.pdf を作成
    - マージモード: --merge /path/to/out.pdf dir1 dir2 ... で全ファイルを結合して 1つの PDF を出力
使い方:
  pip3 install --user img2pdf
  python3 create_pdf.py dir1 dir2 ...
  python3 create_pdf.py --merge /path/to/out.pdf dir1 dir2 ...
補足:
  ファイル名ソートは元の bash と同等に、
  アンダースコア区切りで 2 番目フィールド（page）を数値で、続いて日付/時刻でソートします。
  大量ファイル（数万枚）ではメモリ注意。分割処理を希望なら追加で出します。
"""
import argparse
from pathlib import Path
import sys
import img2pdf
import re

# ファイル名パターンからソートキーを作る（bash: sort -t_ -k2,2n -k3,4 と同等）
_key_re = re.compile(r'^(?:kindle|Kindle)[ _-]?([^_]+)_(\d{8})_(\d{6})', re.IGNORECASE)

def sort_key(p: Path):
    name = p.name
    m = _key_re.match(name)
    if m:
        page = m.group(1)
        date = m.group(2)
        time = m.group(3)
        try:
            page_k = int(page)
        except Exception:
            page_k = page
        return (0, page_k, date, time, name)
    # フォールバック: ファイル名そのもの（安定ソート）
    return (1, name)

def collect_kindles_from_dir(d: Path):
    files = []
    if not d.exists():
        return files
    if d.is_file():
        # 直接ファイル指定された場合（jpg/jpeg）
        if d.suffix.lower() in ('.jpg', '.jpeg') and d.name.lower().startswith('kindle_'):
            return [d]
        return []
    for f in sorted(d.iterdir()):
        if f.is_file():
            if f.suffix.lower() in ('.jpg', '.jpeg') and f.name.lower().startswith('kindle_'):
                files.append(f)
    return files

def write_pdf_from_list(paths, outpath: Path):
    # parent 存在確認
    outpath.parent.mkdir(parents=True, exist_ok=True)
    # img2pdf.convert にパスリストを渡す（JPEG は埋め込み）
    with open(outpath, "wb") as f:
        f.write(img2pdf.convert([str(p) for p in paths]))

def main():
    parser = argparse.ArgumentParser(description="kindle_*.jpg を PDF にまとめる (bash と同じ出力命名規則対応)")
    parser.add_argument('paths', nargs='+', help='入力ディレクトリまたは単体ファイル（複数可）')
    parser.add_argument('--merge', metavar='OUT.pdf', default=None, help='全てを結合して指定した出力ファイルを作る')
    args = parser.parse_args()

    inputs = [Path(p) for p in args.paths]

    if args.merge:
        # マージモード: 全ディレクトリ/ファイルをまとめて1つのPDFに
        all_files = []
        for p in inputs:
            if p.is_dir():
                all_files.extend(collect_kindles_from_dir(p))
            elif p.is_file():
                if p.suffix.lower() in ('.jpg', '.jpeg') and p.name.lower().startswith('kindle_'):
                    all_files.append(p)
        if not all_files:
            print("エラー: マージ対象のファイルが見つかりません。", file=sys.stderr)
            sys.exit(1)
        # ソート
        all_sorted = sorted(all_files, key=sort_key)
        outpath = Path(args.merge)
        print(f"情報: 合計 {len(all_sorted)} 件を結合して {outpath} を作成します。")
        try:
            write_pdf_from_list(all_sorted, outpath)
        except Exception as e:
            print("エラー: PDF 作成に失敗しました:", e, file=sys.stderr)
            sys.exit(2)
        print("完了:", outpath)
        return

    # 個別PDFモード: 各ディレクトリごとに <realpath(dir)>.pdf を作る
    for p in inputs:
        if p.is_file():
            # 単体ファイルを渡された場合は、そのファイル名のあるディレクトリを出力先にする挙動は bash と異なるため、
            # ここでは単体ファイル -> 同ディレクトリ/ファイル名ベースの PDF を作る（柔軟性）
            files = [p] if p.suffix.lower() in ('.jpg', '.jpeg') and p.name.lower().startswith('kindle_') else []
            if not files:
                print(f"スキップ: 変換対象外または存在しないファイル: {p}", file=sys.stderr)
                continue
            # 出力: <realpath(file)>.pdf
            out_pdf = p.resolve().with_suffix('.pdf')
        else:
            if not p.exists():
                print(f"警告: ディレクトリが見つかりません（スキップ）: {p}", file=sys.stderr)
                continue
            files = collect_kindles_from_dir(p)
            if not files:
                print(f"スキップ: 変換対象がありません: {p}", file=sys.stderr)
                continue
            # 出力名は bash と同じく <realpath(dir)>.pdf
            out_pdf = p.resolve()
            # Path.resolve() がディレクトリなので .with_suffix で .pdf に
            out_pdf = Path(str(out_pdf) + ".pdf")

        files_sorted = sorted(files, key=sort_key)
        print(f"処理: {p} -> {out_pdf} (対象: {len(files_sorted)} 件)")
        try:
            write_pdf_from_list(files_sorted, out_pdf)
        except Exception as e:
            print(f"エラー: PDF 作成に失敗しました: {p} -> {e}", file=sys.stderr)
            continue
        print("完了:", out_pdf)

if __name__ == "__main__":
    main()
