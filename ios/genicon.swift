#!/usr/bin/env swift
// Generates AppIcon pngs into ClashCtl/Resources/Assets.xcassets/AppIcon.appiconset/.
// Run from the ios/ directory:  swift genicon.swift
import AppKit
import CoreGraphics
import Foundation

let outDir = "ClashCtl/Resources/Assets.xcassets/AppIcon.appiconset"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let entries: [(name: String, px: Int)] = [
    ("Icon-Notification-20@1x", 20), ("Icon-Notification-20@2x", 40),
    ("Icon-Spotlight-29@1x", 29), ("Icon-Spotlight-29@2x", 58),
    ("Icon-App-40@1x", 40), ("Icon-App-40@2x", 80),
    ("Icon-App-76@1x", 76), ("Icon-App-76@2x", 152),
    ("Icon-App-83.5@2x", 167), ("Icon-App-1024@1x", 1024),
]

func drawIcon(px: Int) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        CGColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 1),
        CGColor(red: 0.02, green: 0.71, blue: 0.80, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: px, y: px), options: [])

    let font = NSFont.systemFont(ofSize: CGFloat(px) * 0.62, weight: .bold)
    let s = NSAttributedString(string: "C", attributes: [
        .font: font, .foregroundColor: NSColor.white,
    ])
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let size = s.size()
    s.draw(at: CGPoint(x: (CGFloat(px) - size.width) / 2, y: (CGFloat(px) - size.height) / 2))
    NSGraphicsContext.current = nil
    NSGraphicsContext.restoreGraphicsState()

    let img = ctx.makeImage()!
    return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
}

for e in entries {
    try drawIcon(px: e.px).write(to: URL(fileURLWithPath: "\(outDir)/\(e.name).png"))
    print("wrote \(e.name).png (\(e.px)px)")
}
