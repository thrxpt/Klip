#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct Config {
    let width: CGFloat = 600
    let height: CGFloat = 360
    let leftCenter = CGPoint(x: 172, y: 160)
    let rightCenter = CGPoint(x: 428, y: 160)
    let version: String?
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func nsColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> NSColor {
    NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func drawCenteredText(
    _ text: String,
    centerX: CGFloat,
    topY: CGFloat,
    font: NSFont,
    color: NSColor,
    kern: CGFloat = 0
) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: paragraph,
        .kern: kern,
    ]
    let attr = NSAttributedString(string: text, attributes: attrs)
    let size = attr.size()
    let rect = CGRect(
        x: centerX - ceil(size.width) / 2.0,
        y: topY,
        width: ceil(size.width),
        height: ceil(size.height)
    )
    attr.draw(in: rect)
}

func renderBackground(config: Config, scale: CGFloat) -> Data {
    let pixelW = Int(config.width * scale)
    let pixelH = Int(config.height * scale)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelW,
        pixelsHigh: pixelH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to allocate bitmap rep")
    }
    rep.size = NSSize(width: config.width, height: config.height)

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create NSGraphicsContext")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Flip to top-left origin matching Finder coordinates
    ctx.translateBy(x: 0, y: config.height)
    ctx.scaleBy(x: 1, y: -1)
    let flippedCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.current = flippedCtx

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    if let bgGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(255, 255, 255), color(245, 245, 247)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: config.width * 0.5, y: 0),
            end: CGPoint(x: config.width * 0.5, y: config.height),
            options: []
        )
    }

    let cx = config.width * 0.5
    let arrowY = config.leftCenter.y
    if let symbol = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)?
        .withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 22, weight: .light)
                .applying(.init(hierarchicalColor: nsColor(29, 29, 31, 0.24)))
        ) {
        let size = symbol.size
        symbol.draw(
            in: CGRect(
                x: cx - size.width / 2.0,
                y: arrowY - size.height / 2.0,
                width: size.width,
                height: size.height
            ),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: true,
            hints: nil
        )
    }

    drawCenteredText(
        "Drag Klip to Applications",
        centerX: cx,
        topY: 298,
        font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
        color: nsColor(60, 60, 67, 0.58),
        kern: -0.08
    )

    _ = config.version

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return png
}

var outDir = "."
var version: String? = nil
var args = Array(CommandLine.arguments.dropFirst())
var i = 0
while i < args.count {
    switch args[i] {
    case "--output-dir":
        i += 1
        guard i < args.count else { fatalError("--output-dir requires a value") }
        outDir = args[i]
    case "--version":
        i += 1
        guard i < args.count else { fatalError("--version requires a value") }
        version = args[i]
    default:
        fatalError("Unknown argument: \(args[i])")
    }
    i += 1
}

let fm = FileManager.default
try fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let config = Config(version: version)
let png1x = renderBackground(config: config, scale: 1.0)
let png2x = renderBackground(config: config, scale: 2.0)

let url1x = URL(fileURLWithPath: outDir).appendingPathComponent("background@1x.png")
let url2x = URL(fileURLWithPath: outDir).appendingPathComponent("background@2x.png")
try png1x.write(to: url1x)
try png2x.write(to: url2x)

let tiffURL = URL(fileURLWithPath: outDir).appendingPathComponent("background.tiff")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
proc.arguments = ["-cathidpicheck", url1x.path, url2x.path, "-out", tiffURL.path]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    fatalError("tiffutil failed with status \(proc.terminationStatus)")
}

print("Generated \(tiffURL.path)")
