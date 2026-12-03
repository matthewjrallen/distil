import AppKit

guard CommandLine.arguments.count == 3,
      let svg = NSImage(contentsOfFile: CommandLine.arguments[1]) else { exit(2) }
let output = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: pixels * 4, bitsPerPixel: 32),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(1) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        context.cgContext.clear(rect)
        svg.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 1 ? "" : "@2x"
        guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
        try data.write(to: output.appending(path: "icon_\(size)x\(size)\(suffix).png"))
    }
}
