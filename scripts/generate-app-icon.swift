// Reproduce with: swift scripts/generate-app-icon.swift /absolute/output-directory
// then copy AppIcon.icns, MenuBarIcon.png and MenuBarIcon@2x.png from there into assets/.
// TASTE-903 direction C (silhouette). Sources are the SVGs in assets/icon/, drawn by the system's own SVG renderer
// (NSImage / CoreSVG, macOS 14+): no new dependency. Reproduce on the same macOS for byte-identical output.
//   app-small.svg → 16 and 32 pt, @1x and @2x (16, 32, 32, 64 px): thicker light bars, sticks cut out
//   app.svg       → 128, 256 and 512 pt, @1x and @2x
//   menubar.svg   → 18 pt template image, @1x and @2x (black and transparent; the system tints it)
import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else { fatalError("Pass output directory") }
let output=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let sources=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("assets/icon")
let set=output.appendingPathComponent("AppIcon.iconset",isDirectory:true)
try FileManager.default.createDirectory(at:set,withIntermediateDirectories:true)

func svg(_ name:String)->NSImage {
    guard let image=NSImage(contentsOf:sources.appendingPathComponent(name)) else {fatalError("Cannot read \(name)")}
    return image
}
func render(_ image:NSImage,pixels:Int,to url:URL) throws {
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    let context=NSGraphicsContext(bitmapImageRep:bitmap)!
    context.imageInterpolation = .high
    NSGraphicsContext.current=context
    NSColor.clear.setFill();NSRect(x:0,y:0,width:pixels,height:pixels).fill()
    image.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels))
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using:.png,properties:[:])!.write(to:url)
}

let large=svg("app.svg"),small=svg("app-small.svg"),menubar=svg("menubar.svg")
for points in [16,32,128,256,512] {for scale in [1,2] {
    let name="icon_\(points)x\(points)\(scale==2 ? "@2x":"").png"
    try render(points<=32 ? small:large,pixels:points*scale,to:set.appendingPathComponent(name))
}}
try render(menubar,pixels:18,to:output.appendingPathComponent("MenuBarIcon.png"))
try render(menubar,pixels:36,to:output.appendingPathComponent("MenuBarIcon@2x.png"))

let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/iconutil")
process.arguments=["-c","icns",set.path,"-o",output.appendingPathComponent("AppIcon.icns").path]
try process.run();process.waitUntilExit();guard process.terminationStatus==0 else {fatalError("iconutil failed")}
