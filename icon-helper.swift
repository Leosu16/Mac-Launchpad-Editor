import AppKit
import Foundation

guard CommandLine.arguments.count == 3 else {
    fputs("usage: icon-helper <app-path> <png-path>\n", stderr)
    exit(2)
}

let appPath = CommandLine.arguments[1]
let outputPath = CommandLine.arguments[2]
let image = NSWorkspace.shared.icon(forFile: appPath)
image.size = NSSize(width: 128, height: 128)

guard
    let tiff = image.tiffRepresentation,
    let bitmap = NSBitmapImageRep(data: tiff),
    let png = bitmap.representation(using: .png, properties: [:])
else {
    fputs("unable to render icon\n", stderr)
    exit(3)
}

try png.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
