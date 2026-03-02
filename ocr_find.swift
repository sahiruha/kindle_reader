// 目的: 画像内の文字列をOCRし、指定した検索文字列の位置(中心/左上)を返す。
// - macOSのVision.frameworkを使用（日本語/英語対応）
// - 縦書きは画像を90°/270°回転させて横向きにしてからOCR
//
// ビルド:
//   xcrun swiftc ocr_find.swift -o ocr_find
//
// 使い方:
//   ./ocr_find <image-path> <query> [lang1,lang2,...] [--mode h|v90|v270|auto]
// 例:
//   ./ocr_find page.jpg "検索文字列"
//   ./ocr_find page.jpg "検索文字列" ja-JP,en-US --mode=auto
//   ./ocr_find page.jpg "Hello" --mode=v90
//
// 出力:
//   JSONを標準出力へ。座標はピクセル、原点は左上。
//   例)
//   {
//     "rotation": 90,
//     "image_width": 1242,
//     "image_height": 2208,
//     "matches": [
//       {
//         "text": "検索文字列",
//         "line": "……検索文字列……",
//         "confidence": 0.87,
//         "bbox": {"x": 100, "y": 200, "width": 180, "height": 36},
//         "center": {"x": 190, "y": 218}
//       }
//     ]
//   }

import Foundation
import Vision
import AppKit
import CoreImage

// MARK: - Utilities

struct Match: Codable {
    struct Point: Codable { let x: Int; let y: Int }
    struct Rect: Codable { let x: Int; let y: Int; let width: Int; let height: Int }
    let text: String
    let line: String
    let confidence: Float
    let bbox: Rect
    let center: Point
}

struct Output: Codable {
    let rotation: Int
    let image_width: Int
    let image_height: Int
    let matches: [Match]
}

enum Mode: String { case h = "h", v90 = "v90", v270 = "v270", auto = "auto" }

// 画像読み込み（CGImage化）
func loadCGImage(from path: String) throws -> CGImage {
    let url = URL(fileURLWithPath: path)
    guard let nsImage = NSImage(contentsOf: url) else {
        throw NSError(domain: "OCR", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "画像を読み込めません: \(path)"])
    }
    var rect = NSRect(origin: .zero, size: nsImage.size)
    guard let cg = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
        throw NSError(domain: "OCR", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "CGImage化に失敗: \(path)"])
    }
    return cg
}

// CGImageを90°/270°回転（その他はそのまま）
func rotateCGImage(_ cg: CGImage, degrees: Int) -> CGImage {
    guard degrees % 360 != 0 else { return cg }
    let radians = CGFloat(Double(degrees) * .pi / 180.0)
    let ciImage = CIImage(cgImage: cg)

    // 回転後のバウンディングボックスを計算
    let transform = CGAffineTransform(rotationAngle: radians)
    let rotatedExtent = ciImage.extent.applying(transform)
    // 原点を戻すため平行移動
    let translate = CGAffineTransform(translationX: -rotatedExtent.origin.x, y: -rotatedExtent.origin.y)
    let finalTransform = transform.concatenating(translate)

    let output = ciImage.transformed(by: finalTransform)
    let context = CIContext(options: nil)
    return context.createCGImage(output, from: output.extent) ?? cg
}

// 正規化矩形(CGRect, 原点は左下, 0..1) -> ピクセル矩形(原点は左上)
func normalizedToPixelRect(_ norm: CGRect, width: Int, height: Int) -> (x: Int, y: Int, w: Int, h: Int) {
    let W = CGFloat(width)
    let H = CGFloat(height)
    let x = norm.origin.x * W
    // Vision座標は原点が左下のため反転
    let yTopLeft = (1.0 - (norm.origin.y + norm.size.height)) * H
    let w = norm.size.width * W
    let h = norm.size.height * H
    return (Int(round(x)), Int(round(yTopLeft)), Int(round(w)), Int(round(h)))
}

// OCR結果からqueryに一致する部分文字列の矩形(できれば厳密、無理なら行の矩形)を返す
func findMatches(in cg: CGImage, langs: [String], query: String) throws -> [Match] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = langs

    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    try handler.perform([request])

    let obs = request.results ?? []
    let width = cg.width
    let height = cg.height
    var results: [Match] = []

    for o in obs {
        guard let best = o.topCandidates(1).first else { continue }
        let lineText = best.string
        guard !query.isEmpty else { continue }

        // 行テキスト内での全一致箇所を探索
        var searchStart = lineText.startIndex
        while let r = lineText.range(of: query, range: searchStart..<lineText.endIndex) {
            // 可能なら部分文字列の厳密なバウンディングボックス
            var rectNorm: CGRect? = nil
            if let vb = try? best.boundingBox(for: r) { // VNRectangleObservation を返す想定
                rectNorm = vb.boundingBox
            }

            // だめなら行全体の矩形でフォールバック
            let usedNorm: CGRect = rectNorm ?? o.boundingBox

            let (px, py, pw, ph) = normalizedToPixelRect(usedNorm, width: width, height: height)
            let cx = px + pw/2
            let cy = py + ph/2

            results.append(Match(
                text: query,
                line: lineText,
                confidence: best.confidence,
                bbox: .init(x: px, y: py, width: pw, height: ph),
                center: .init(x: cx, y: cy)
            ))

            searchStart = r.upperBound
        }
    }

    return results
}

// 与えられた回転で検索実行
func runOnce(src: CGImage, degrees: Int, langs: [String], query: String) throws -> (rot: Int, matches: [Match], w: Int, h: Int) {
    let img = (degrees == 0) ? src : rotateCGImage(src, degrees: degrees)
    let matches = try findMatches(in: img, langs: langs, query: query)
    return (degrees, matches, img.width, img.height)
}

// MARK: - CLI 引数

func parseArgs() -> (path: String, query: String, langs: [String], mode: Mode) {
    var path: String?
    var query: String?
    var langs = ["ja-JP", "en-US"]
    var mode: Mode = .h

    var i = 1
    while i < CommandLine.arguments.count {
        let arg = CommandLine.arguments[i]
        if arg == "--mode", i + 1 < CommandLine.arguments.count {
            let v = CommandLine.arguments[i + 1]
            mode = Mode(rawValue: v) ?? .h
            i += 2
            continue
        }
        if path == nil {
            path = arg
        } else if query == nil {
            query = arg
        } else if arg.hasPrefix("--") {
            // 無視（未知オプション）
        } else {
            // 3番目の位置引数は言語とみなす（カンマ区切り）
            langs = arg.split(separator: ",").map { String($0) }
        }
        i += 1
    }

    guard let p = path, let q = query else {
        fputs("""
        使い方: \(CommandLine.arguments[0]) <image-path> <query> [lang1,lang2,...] [--mode h|v90|v270|auto]
          例: \(CommandLine.arguments[0]) page.jpg "検索文字列"
              \(CommandLine.arguments[0]) page.jpg "検索文字列" ja-JP,en-US --mode=auto
        """, stderr)
        exit(2)
    }
    return (p, q, langs, mode)
}

// MARK: - Main

let (path, query, langs, mode) = parseArgs()

do {
    let src = try loadCGImage(from: path)

    switch mode {
    case .h:
        let (rot, matches, w, h) = try runOnce(src: src, degrees: 0, langs: langs, query: query)
        let out = Output(rotation: rot, image_width: w, image_height: h, matches: matches)
        let data = try JSONEncoder().encode(out)
        if let s = String(data: data, encoding: .utf8) { print(s) }
    case .v90:
        let (rot, matches, w, h) = try runOnce(src: src, degrees: 90, langs: langs, query: query)
        let out = Output(rotation: rot, image_width: w, image_height: h, matches: matches)
        let data = try JSONEncoder().encode(out)
        if let s = String(data: data, encoding: .utf8) { print(s) }
    case .v270:
        let (rot, matches, w, h) = try runOnce(src: src, degrees: 270, langs: langs, query: query)
        let out = Output(rotation: rot, image_width: w, image_height: h, matches: matches)
        let data = try JSONEncoder().encode(out)
        if let s = String(data: data, encoding: .utf8) { print(s) }
    case .auto:
        let cands = try [
            runOnce(src: src, degrees: 0, langs: langs, query: query),
            runOnce(src: src, degrees: 90, langs: langs, query: query),
            runOnce(src: src, degrees: 270, langs: langs, query: query),
        ]
        // ヒット数が最も多い回転を採用。タイは画像高さ(=テキスト量の目安)でブレーク。
        let best = cands.max { lhs, rhs in
            if lhs.matches.count == rhs.matches.count { return (lhs.h < rhs.h) }
            return lhs.matches.count < rhs.matches.count
        }!
        fputs("[auto] chosen rotation: \(best.rot)°\n", stderr)
        let out = Output(rotation: best.rot, image_width: best.w, image_height: best.h, matches: best.matches)
        let data = try JSONEncoder().encode(out)
        if let s = String(data: data, encoding: .utf8) { print(s) }
    }
} catch {
    fputs("エラー: \(error.localizedDescription)\n", stderr)
    exit(1)
}

