#!/usr/bin/env swift
// Renders the iOS app icon from Norish's brand mark (scripts/assets/brand-glyph.png, the
// transparent N-and-fork from apps/mobile/assets/brand/adaptive-icon.png) in the three
// appearances iOS 26 asks for: light, dark and tinted.
//   swift scripts/make-app-icon.swift
import AppKit
import CoreGraphics

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let glyphURL = root.appending(path: "scripts/assets/brand-glyph.png")
let outDir = root.appending(path: "Norish/Assets.xcassets/AppIcon.appiconset")
let size = 1024

guard let source = CGImageSourceCreateWithURL(glyphURL as CFURL, nil),
      let glyph = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("no glyph") }

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

struct Variant {
    let file: String
    let background: [CGColor]?   // top → bottom; nil leaves it transparent
    let glyph: [CGColor]         // top → bottom
    let glow: CGColor?           // a soft light from the top left, for depth under the glass
    let shadow: CGColor?
}

let variants = [
    Variant(file: "AppIcon-Light.png",
            background: [color(0xFBF7EC), color(0xEFE6D0)],
            glyph: [color(0x3E7B4C), color(0x2C5735)],
            glow: color(0xFFFFFF, 0.55), shadow: color(0x1E3A25, 0.28)),
    Variant(file: "AppIcon-Dark.png",
            background: [color(0x24442C), color(0x10221A)],
            glyph: [color(0xF8F1DF), color(0xE3D7BA)],
            glow: color(0x6FA77B, 0.30), shadow: color(0x000000, 0.45)),
    Variant(file: "AppIcon-Tinted.png",
            background: [color(0x000000), color(0x000000)],
            glyph: [color(0xFFFFFF), color(0xBDBDBD)],
            glow: nil, shadow: nil),
]

func render(_ v: Variant) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // Every variant fills its background, and App Store Connect refuses an icon with an alpha
    // channel, so the image has none.
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let full = CGRect(x: 0, y: 0, width: size, height: size)

    if let bg = v.background {
        let gradient = CGGradient(colorsSpace: space, colors: bg as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])
    }
    if let glow = v.glow {
        let gradient = CGGradient(colorsSpace: space, colors: [glow, glow.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: 260, y: 860), startRadius: 0,
                               endCenter: CGPoint(x: 260, y: 860), endRadius: 760, options: [])
    }

    // The adaptive glyph sits in Android's safe zone; iOS icons carry the mark larger.
    let scale: CGFloat = 1.22
    let side = CGFloat(size) * scale
    let rect = CGRect(x: (CGFloat(size) - side) / 2, y: (CGFloat(size) - side) / 2 - 6, width: side, height: side)

    // Draw the mark's gradient through the glyph as a mask, with a soft drop shadow beneath it.
    ctx.saveGState()
    if let shadow = v.shadow {
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: shadow)
    }
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.clip(to: rect, mask: glyph)
    let gradient = CGGradient(colorsSpace: space, colors: v.glyph as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    let image = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appending(path: v.file))
    _ = full
    print("wrote", v.file)
}

variants.forEach(render)
