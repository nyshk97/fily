#!/usr/bin/env swift
import AppKit

// Filyのアプリアイコン（macOS 26向けのフルブリード。角丸・余白・影はシステムが付けるので描かない）。
// デザイン: 青い地に、白い3つの列。まん中の列の1行だけ色を付けて、選んだファイルを表す。
// 使い方: swift scripts/make_icon.swift          → Sources/Assets.xcassets/AppIcon.appiconset
//         swift scripts/make_icon.swift --dev    → Sources/Assets.xcassets/AppIconDev.appiconset（DEVの帯付き）
// 生成したPNGはコミットする（毎回のビルドでは作らない）。

let dev = CommandLine.arguments.contains("--dev")
let outDir = "Sources/Assets.xcassets/\(dev ? "AppIconDev" : "AppIcon").appiconset"

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func render(_ px: Int) -> NSBitmapImageRep {
    let s = CGFloat(px)
    // alphaなしで作る（全面を塗るので不要）
    let cg = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
    NSGradient(starting: color(0x2F7BF5), ending: color(0x1746B8))!.draw(in: NSRect(x: 0, y: 0, width: s, height: s), angle: -90)

    // 3つの列
    let colW = s * 0.2, gap = s * 0.055, colH = s * 0.5
    let x0 = (s - (colW * 3 + gap * 2)) / 2, y0 = (s - colH) / 2
    for i in 0..<3 {
        let rect = NSRect(x: x0 + CGFloat(i) * (colW + gap), y: y0, width: colW, height: colH)
        color(0xFFFFFF, i == 2 ? 0.55 : 0.95).setFill()
        NSBezierPath(roundedRect: rect, xRadius: s * 0.035, yRadius: s * 0.035).fill()
    }
    // まん中の列の、選んだ行
    let rowH = colH * 0.16
    let sel = NSRect(x: x0 + colW + gap + colW * 0.12, y: y0 + colH * 0.56, width: colW * 0.76, height: rowH)
    color(0x1746B8).setFill()
    NSBezierPath(roundedRect: sel, xRadius: rowH * 0.35, yRadius: rowH * 0.35).fill()

    if dev {
        let band = NSRect(x: 0, y: 0, width: s, height: s * 0.24)
        color(0xF2B705).setFill()
        band.fill()
        let str = NSAttributedString(string: "DEV", attributes: [
            .font: NSFont.systemFont(ofSize: s * 0.17, weight: .heavy), .foregroundColor: color(0x1D1D1F), .kern: s * 0.012,
        ])
        let line = CTLineCreateWithAttributedString(str)
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        str.draw(at: CGPoint(x: band.midX - b.midX, y: band.midY - b.midY))
    }
    NSGraphicsContext.restoreGraphicsState()
    return NSBitmapImageRep(cgImage: cg.makeImage()!)
}

try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
for px in [16, 32, 64, 128, 256, 512, 1024] {
    let png = render(px).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: "\(outDir)/icon_\(px).png"))
}
let contents = """
{
  "images" : [
    { "filename" : "icon_16.png",   "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_32.png",   "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32.png",   "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_64.png",   "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128.png",  "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_256.png",  "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256.png",  "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_512.png",  "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512.png",  "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_1024.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}

"""
try! contents.write(toFile: "\(outDir)/Contents.json", atomically: true, encoding: .utf8)
print("OK: \(outDir)")
