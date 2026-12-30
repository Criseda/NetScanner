// Draws the Windows app's icon file and Store images from the shared
// icon, docs/assets/icon.svg. The small sizes use icon-small.svg, the
// same picture drawn on a 16 pixel grid, because the full one blurs
// there.
//
// The images are checked in, so only a change to the icon needs this.
// It runs on a Mac: macOS draws SVG without anything installed.
//
// Usage, from the top of the repository:
//   swift apps/windows/Scripts/make-images.swift

import AppKit

func load(_ path: String) -> NSImage {
    guard let image = NSImage(contentsOfFile: path) else {
        fatalError("cannot read \(path): run this from the top of the repository")
    }
    return image
}

let full = load("docs/assets/icon.svg")
let small = load("docs/assets/icon-small.svg")
let images = "apps/windows/NetScannerDesktop (Package)/Images/"

/// A PNG of the given size in pixels, with the icon in its middle.
func png(_ width: Int, _ height: Int, icon: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!.retagging(with: .sRGB)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.imageInterpolation = .high
    // On the grid's own size and its double, every line is whole pixels.
    let drawing = icon <= 24 || icon == 32 ? small : full
    drawing.draw(in: NSRect(x: (width - icon) / 2, y: (height - icon) / 2, width: icon, height: icon))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

/// An .ico file: a directory of the sizes, then a PNG for each.
func ico(_ sizes: [Int]) -> Data {
    func bytes(_ value: Int, _ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
    }
    var directory = bytes(0, 2) + bytes(1, 2) + bytes(sizes.count, 2)
    var pictures = Data()
    for size in sizes {
        let picture = png(size, size, icon: size)
        // A size of 256 is written as 0: the field is one byte.
        directory += bytes(size, 1) + bytes(size, 1) + bytes(0, 2) + bytes(1, 2) + bytes(32, 2)
        directory += bytes(picture.count, 4) + bytes(6 + 16 * sizes.count + pictures.count, 4)
        pictures += picture
    }
    return directory + pictures
}

func save(_ data: Data, _ path: String) throws {
    try data.write(to: URL(fileURLWithPath: path))
}

try save(ico([16, 20, 24, 32, 40, 48, 64, 256]), "apps/windows/NetScannerDesktop/Assets/AppIcon.ico")
// The window draws the icon itself in the title bar and in Settings.
try save(Data(contentsOf: URL(fileURLWithPath: "docs/assets/icon-small.svg")),
         "apps/windows/NetScannerDesktop/Assets/AppIconSmall.svg")

try save(png(50, 50, icon: 50), images + "StoreLogo.png")
try save(png(48, 48, icon: 48), images + "LockScreenLogo.scale-200.png")
try save(png(88, 88, icon: 88), images + "Square44x44Logo.scale-200.png")
try save(png(300, 300, icon: 300), images + "Square150x150Logo.scale-200.png")
try save(png(620, 300, icon: 160), images + "Wide310x150Logo.scale-200.png")
try save(png(1240, 600, icon: 240), images + "SplashScreen.scale-200.png")
// The taskbar and Start take these as they are, without a plate behind.
// Windows asks for a light theme copy too, even of the same picture.
for size in [16, 24, 32, 48, 256] {
    let picture = png(size, size, icon: size)
    for form in ["unplated", "lightunplated"] {
        try save(picture, images + "Square44x44Logo.targetsize-\(size)_altform-\(form).png")
    }
}
