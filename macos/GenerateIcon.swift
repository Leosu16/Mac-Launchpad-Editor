import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else { exit(2) }
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()
NSColor.clear.setFill()
NSRect(origin: .zero, size: size).fill()

let outer = NSBezierPath(roundedRect: NSRect(x: 72, y: 72, width: 880, height: 880), xRadius: 205, yRadius: 205)
let gradient = NSGradient(starting: NSColor(calibratedRed: 0.25, green: 0.65, blue: 1.0, alpha: 1), ending: NSColor(calibratedRed: 0.41, green: 0.28, blue: 0.96, alpha: 1))!
gradient.draw(in: outer, angle: -45)

let tileSize: CGFloat = 174
let gap: CGFloat = 46
let gridWidth = tileSize * 3 + gap * 2
let start = (1024 - gridWidth) / 2
NSColor.white.withAlphaComponent(0.96).setFill()
for row in 0..<3 {
    for column in 0..<3 {
        let x = start + CGFloat(column) * (tileSize + gap)
        let y = start + CGFloat(row) * (tileSize + gap)
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: tileSize, height: tileSize), xRadius: 43, yRadius: 43).fill()
    }
}
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else { exit(3) }
try png.write(to: output, options: .atomic)
