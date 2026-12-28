import Foundation
import AppKit

// TypeCounter 图标：深紫渐变圆角底 + 白色「字」+ 浅紫输入光标
// 用法：swiftc -O -framework AppKit scripts/make_icon.swift -o build/make_icon && build/make_icon <iconset_dir>

private func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a)
}

private func render(size: Int, to url: URL) {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = s * 0.055
    let rect = NSRect(x: inset, y: inset, width: s - 2*inset, height: s - 2*inset)
    let radius = rect.width * 0.2237
    let bg = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let grad = NSGradient(starting: color(106, 33, 199), ending: color(66, 10, 136))!
    grad.draw(in: bg, angle: -90)

    color(201, 184, 232, 0.35).setStroke()
    bg.lineWidth = max(0.8, s * 0.004)
    bg.stroke()

    let font = NSFont.systemFont(ofSize: s * 0.56, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white
    ]
    let glyph = NSAttributedString(string: "字", attributes: attrs)
    let ts = glyph.size()
    glyph.draw(at: NSPoint(x: (s - ts.width) / 2, y: s * 0.50 - ts.height * 0.5))

    // 右上角浅紫点缀，平衡构图
    let dotR = s * 0.045
    let dot = NSBezierPath(ovalIn: NSRect(x: s * 0.72 - dotR, y: s * 0.76 - dotR,
                                          width: dotR * 2, height: dotR * 2))
    color(220, 209, 242, 0.9).setFill()
    dot.fill()

    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/AppIcon.iconset")
try! FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let specs: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]
for (name, size) in specs {
    render(size: size, to: outDir.appendingPathComponent(name))
}
print("Generated iconset: \(outDir.path)")
