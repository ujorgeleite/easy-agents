// Renders the app icons and the docs images from the SwiftUI drawing of Meu querido.
// Run with `make icons`. Compiled together with Sources/EasyAgents/Mascot.swift.
import AppKit
import SwiftUI

@main
struct RenderIcons {
    @MainActor
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
        let fm = FileManager.default

        // macOS: an .iconset, turned into AppIcon.icns by iconutil (see the Makefile).
        let iconset = root.appendingPathComponent("packaging/AppIcon.iconset")
        try? fm.removeItem(at: iconset)
        try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            try write(MascotIcon(), side: base, to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
            try write(MascotIcon(), side: base * 2, to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
        }

        // iOS: one 1024 px image, full bleed (iOS rounds the corners).
        let appicon = root.appendingPathComponent("ios/EasyAgentsPhone/Assets.xcassets/AppIcon.appiconset")
        try fm.createDirectory(at: appicon, withIntermediateDirectories: true)
        try write(MascotIcon(fullBleed: true), side: 1024, to: appicon.appendingPathComponent("AppIcon.png"), opaque: true)
        try Data("""
        {
          "images" : [
            { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
          ],
          "info" : { "author" : "xcode", "version" : 1 }
        }
        """.utf8).write(to: appicon.appendingPathComponent("Contents.json"))
        try Data(#"{ "info" : { "author" : "xcode", "version" : 1 } }"#.utf8)
            .write(to: appicon.deletingLastPathComponent().appendingPathComponent("Contents.json"))

        // Docs: the icon and the four moods.
        let assets = root.appendingPathComponent("docs/assets")
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        try write(MascotIcon(), side: 512, to: assets.appendingPathComponent("icon.png"))
        for (name, mood) in [("calm", Mascot.Mood.calm), ("alert", .alert), ("focus", .focus), ("happy", .happy)] {
            try write(Mascot(mood: mood, animated: false), side: 480, to: assets.appendingPathComponent("meu-querido-\(name).png"))
        }
        print("Icons written under \(root.path)")
    }

    @MainActor
    static func write<V: View>(_ view: V, side: Int, to url: URL, opaque: Bool = false) throws {
        let renderer = ImageRenderer(content: view.frame(width: CGFloat(side), height: CGFloat(side)))
        renderer.scale = 1
        renderer.isOpaque = opaque
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
    }
}
