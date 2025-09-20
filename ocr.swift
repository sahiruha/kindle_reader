// 目的: macOSのVision.frameworkで画像OCR（日本語/英語対応）。
//      縦書きは画像を90°/270°回転させて横向きにしてからOCR。
// 使い方:
//   xcrun swiftc ocr.swift -o ocr
//   ./ocr /path/to/img.jpg                         # 横書き（デフォルト）
//   ./ocr /path/to/img.jpg ja-JP,en-US --mode=v90  # 縦書き(右回転=時計回り90°)
//   ./ocr /path/to/img.jpg --mode=v270             # 縦書き(左回転=反時計回り90°)
//   ./ocr /path/to/img.jpg --mode=auto             # 自動(無回転/90/270で最良を採用)
//   ./ocr /path/to/img.jpg en-US                   # 言語指定（カンマ区切り）
// メモ:
//   - --mode=h|v90|v270|auto の4種
//   - autoはOCR結果のテキスト長が最大のものを採用（簡易スコア）
import Foundation
import Vision
import AppKit
import CoreImage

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

// OCR実行（テキストと簡易スコアを返す）
func recognizeText(_ cg: CGImage, langs: [String]) throws -> (text: String, score: Int) {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = langs

    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    try handler.perform([request])

    let observations = request.results ?? []
    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
    let text = lines.joined(separator: "\n")
    // 簡易スコア: 文字数（空白等除去）を採用
    let score = text.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count
    return (text, score)
}

// CLI引数
enum Mode: String {
    case h     = "h"      // 無回転（横書き）
    case v90   = "v90"    // 時計回り90°（縦書きを横に）
    case v270  = "v270"   // 反時計回り90°
    case auto  = "auto"   // 自動（h, v90, v270 から最良）
}

func parseArgs() -> (path: String, langs: [String], mode: Mode) {
    var path: String?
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
        } else if arg.hasPrefix("--") {
            // 無視（未知オプション）
        } else {
            // 2番目の位置引数は言語とみなす（カンマ区切り）
            langs = arg.split(separator: ",").map { String($0) }
        }
        i += 1
    }

    if path == nil {
        fputs("""
        使い方: \(CommandLine.arguments[0]) <image-path> [lang1,lang2,...] [--mode h|v90|v270|auto]
          例: \(CommandLine.arguments[0]) page.jpg
              \(CommandLine.arguments[0]) page.jpg ja-JP,en-US --mode=v90
              \(CommandLine.arguments[0]) page.jpg --mode=auto
        """, stderr)
        exit(2)
    }
    return (path!, langs, mode)
}

// メイン
let (path, langs, mode) = parseArgs()

do {
    let src = try loadCGImage(from: path)

    func ocrWithRotation(_ degrees: Int) throws -> (String, Int) {
        let img = (degrees == 0) ? src : rotateCGImage(src, degrees: degrees)
        return try recognizeText(img, langs: langs)
    }

    switch mode {
    case .h:
        let (text, _) = try ocrWithRotation(0)
        print(text)
    case .v90:
        let (text, _) = try ocrWithRotation(90)
        print(text)
    case .v270:
        let (text, _) = try ocrWithRotation(270)
        print(text)
    case .auto:
        let candidates = [
            (rot: 0,   try ocrWithRotation(0)),
            (rot: 90,  try ocrWithRotation(90)),
            (rot: 270, try ocrWithRotation(270))
        ]
        // スコア最大を採用
        let best = candidates.max { $0.1.1 < $1.1.1 }!
        fputs("[auto] chosen rotation: \(best.rot)°\n", stderr)
        print(best.1.0)
    }
} catch {
    fputs("エラー: \(error.localizedDescription)\n", stderr)
    exit(1)
}
