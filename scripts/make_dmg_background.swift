import Foundation
import AppKit
import CoreGraphics
import CoreText

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make_dmg_background.swift <output-png-path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let width = 660
let height = 420
let size = CGSize(width: width, height: height)

let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Failed to create CGContext")
}

// Braun Ceramic White gradient background (#F7F6F2 -> #EFECE7)
let bgColors = [
    CGColor(red: 0.968, green: 0.964, blue: 0.948, alpha: 1.0),
    CGColor(red: 0.937, green: 0.929, blue: 0.906, alpha: 1.0)
] as CFArray
let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: 0, y: 0), options: [])

// Subtle recessed ceramic trays at App (x=175, y=220 top-down -> CG y=200) and Applications (x=485)
func drawTray(center: CGPoint) {
    let rect = CGRect(x: center.x - 84, y: center.y - 84, width: 168, height: 168)
    let path = CGPath(roundedRect: rect, cornerWidth: 26, cornerHeight: 26, transform: nil)
    ctx.saveGState()
    ctx.setFillColor(red: 0.922, green: 0.914, blue: 0.894, alpha: 1.0)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.setStrokeColor(red: 0.835, green: 0.825, blue: 0.800, alpha: 1.0)
    ctx.setLineWidth(1.25)
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}

drawTray(center: CGPoint(x: 175, y: 205))
drawTray(center: CGPoint(x: 485, y: 205))

// Braun Sunset Orange arrow between trays (center y = 205)
ctx.saveGState()
let arrowColor = CGColor(red: 0.878, green: 0.337, blue: 0.106, alpha: 1.0)
ctx.setStrokeColor(arrowColor)
ctx.setFillColor(arrowColor)
ctx.setLineWidth(3.5)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

ctx.move(to: CGPoint(x: 288, y: 205))
ctx.addLine(to: CGPoint(x: 368, y: 205))
ctx.strokePath()

ctx.move(to: CGPoint(x: 356, y: 215))
ctx.addLine(to: CGPoint(x: 370, y: 205))
ctx.addLine(to: CGPoint(x: 356, y: 195))
ctx.strokePath()
ctx.restoreGState()

// Draw centered crisp typography via NSGraphicsContext
let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = nsCtx

let titleAttr: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
    .foregroundColor: NSColor(red: 0.114, green: 0.114, blue: 0.122, alpha: 1.0)
]
let titleStr = "DIT Auto Import  v1.2.0"
let titleSize = (titleStr as NSString).size(withAttributes: titleAttr)
(titleStr as NSString).draw(
    at: CGPoint(x: (CGFloat(width) - titleSize.width) / 2.0, y: CGFloat(height) - 58),
    withAttributes: titleAttr
)

let subAttr: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
    .foregroundColor: NSColor(red: 0.44, green: 0.43, blue: 0.40, alpha: 1.0)
]
let subStr = "将左侧 DITAutoImport.app 拖入右侧 Applications 文件夹即可安装"
let subSize = (subStr as NSString).size(withAttributes: subAttr)
(subStr as NSString).draw(
    at: CGPoint(x: (CGFloat(width) - subSize.width) / 2.0, y: 42),
    withAttributes: subAttr
)

NSGraphicsContext.restoreGraphicsState()

guard let cgImg = ctx.makeImage(),
      let pngData = NSBitmapImageRep(cgImage: cgImg).representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}
try pngData.write(to: outputURL, options: .atomic)
print("Generated DMG background -> \(outputURL.path)")
