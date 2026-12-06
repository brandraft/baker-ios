#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Refresh the About images from the same Icon Composer document Xcode builds.
// About shows the icon at 112 pt, so it needs 336 px (@3x). ictool renders Display P3
// at 16 bits per channel; the images are redrawn into 8-bit sRGB to keep them small.
let side = 336
let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let resources = project.appendingPathComponent("app/App/Resources")
let locate = Process()
let output = Pipe()
locate.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
locate.arguments = ["-p"]
locate.standardOutput = output
try locate.run()
locate.waitUntilExit()
guard locate.terminationStatus == 0 else { exit(locate.terminationStatus) }
let developer = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    .trimmingCharacters(in: .whitespacesAndNewlines)
let tool = URL(fileURLWithPath: developer).deletingLastPathComponent()
    .appendingPathComponent("Applications/Icon Composer.app/Contents/Executables/ictool")
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("baker-about-icon-\(getpid()).png")
// With a directory argument, also export the tinted Home Screen rendition for inspection.
let proof = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
if let proof { try FileManager.default.createDirectory(at: proof, withIntermediateDirectories: true) }
for appearance in (proof == nil ? ["Default", "Dark"] : ["Default", "Dark", "TintedLight"]) {
    let export = Process()
    export.executableURL = tool
    export.arguments = [resources.appendingPathComponent("AppIcon.icon").path, "--export-image",
                        "--output-file", scratch.path,
                        "--platform", "iOS", "--rendition", appearance, "--width", "\(side)", "--height", "\(side)", "--scale", "1"]
    try export.run()
    export.waitUntilExit()
    guard export.terminationStatus == 0 else { exit(export.terminationStatus) }
    guard let source = CGImageSourceCreateWithURL(scratch as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    let target = proof?.appendingPathComponent("\(appearance).png") ?? resources.appendingPathComponent("Assets.xcassets/AboutIcon.imageset/\(appearance).png")
    guard let converted = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
    CGImageDestinationAddImage(destination, converted, nil)
    guard CGImageDestinationFinalize(destination) else { exit(1) }
}
try? FileManager.default.removeItem(at: scratch)
