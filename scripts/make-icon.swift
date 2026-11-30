// Usage: swift make-icon.swift <source.png> <output.iconset-dir>
//
// design/app-icon.png is an opaque square with white corners. This tool:
//   1. makes the white area outside the squircle transparent (flood fill from the border),
//   2. fits the artwork to Apple's icon grid (824 pt body on a 1024 pt canvas),
//   3. writes every size an .icns needs. Artwork is not redrawn or recoloured.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else { FileHandle.standardError.write(Data("usage: make-icon <png> <iconset>\n".utf8)); exit(2) }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1)
}

guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("cannot read \(args[1])") }

let width = image.width, height = image.height
var pixels = [UInt8](repeating: 0, count: width * height * 4)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmap = CGImageAlphaInfo.premultipliedLast.rawValue
pixels.withUnsafeMutableBytes { buffer in
    let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmap)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
}

// 1. Flood fill the near-white background from every border pixel.
func isWhite(_ index: Int) -> Bool {
    pixels[index * 4] >= 238 && pixels[index * 4 + 1] >= 238 && pixels[index * 4 + 2] >= 238
}
var background = [Bool](repeating: false, count: width * height)
var stack: [Int] = []
func seed(_ x: Int, _ y: Int) {
    let i = y * width + x
    if !background[i] && isWhite(i) { background[i] = true; stack.append(i) }
}
for x in 0..<width { seed(x, 0); seed(x, height - 1) }
for y in 0..<height { seed(0, y); seed(width - 1, y) }
while let i = stack.popLast() {
    let x = i % width, y = i / width
    if x > 0 { seed(x - 1, y) }
    if x < width - 1 { seed(x + 1, y) }
    if y > 0 { seed(x, y - 1) }
    if y < height - 1 { seed(x, y + 1) }
}

// Grow the transparent area by 2 px to drop the white anti-aliasing fringe.
var cleared = background
for _ in 0..<2 {
    var next = cleared
    for y in 1..<(height - 1) {
        for x in 1..<(width - 1) where !cleared[y * width + x] {
            let i = y * width + x
            if cleared[i - 1] || cleared[i + 1] || cleared[i - width] || cleared[i + width] { next[i] = true }
        }
    }
    cleared = next
}
var minX = width, minY = height, maxX = 0, maxY = 0
for y in 0..<height {
    for x in 0..<width {
        let i = y * width + x
        if cleared[i] {
            pixels[i * 4] = 0; pixels[i * 4 + 1] = 0; pixels[i * 4 + 2] = 0; pixels[i * 4 + 3] = 0
        } else {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
    }
}
guard maxX > minX, maxY > minY else { fail("no artwork found") }

let masked: CGImage = pixels.withUnsafeMutableBytes { buffer in
    CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
              bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmap)!.makeImage()!
}
let crop = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
guard let artwork = masked.cropping(to: crop) else { fail("crop failed") }

// 2. Master 1024 canvas: artwork scaled to an 824 pt body, centred.
func render(size: Int) -> CGImage {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: colorSpace, bitmapInfo: bitmap)!
    context.interpolationQuality = .high
    let scale = CGFloat(size) / 1024
    let body = 824 * scale
    let side = max(CGFloat(artwork.width), CGFloat(artwork.height))
    let w = CGFloat(artwork.width) / side * body, h = CGFloat(artwork.height) / side * body
    context.draw(artwork, in: CGRect(x: (CGFloat(size) - w) / 2, y: (CGFloat(size) - h) / 2, width: w, height: h))
    return context.makeImage()!
}

// 3. Write the iconset.
try? FileManager.default.createDirectory(atPath: args[2], withIntermediateDirectories: true)
let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, pixelSize) in sizes {
    let url = URL(fileURLWithPath: args[2]).appendingPathComponent(name + ".png")
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fail("cannot write \(url.path)") }
    CGImageDestinationAddImage(destination, render(size: pixelSize), nil)
    guard CGImageDestinationFinalize(destination) else { fail("write failed: \(url.path)") }
}
print("wrote \(sizes.count) icon sizes to \(args[2])")
