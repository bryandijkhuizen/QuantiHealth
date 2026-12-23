#if canImport(AppKit)
// Tekent de schermen als afbeelding en legt ze naast het ontwerp.
//   render <map ontwerp/schermen> <map voor uitvoer> [deel van de naam] [--licht]
// Per scherm komt er <naam>.png (ons scherm) en <naam>-naast.png (ontwerp | ons scherm | verschil).
import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import VitaskateUI

func load(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

func save(_ image: CGImage, _ url: URL) {
    guard let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dst, image, nil)
    CGImageDestinationFinalize(dst)
}

func pixels(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: w * h * 4)
    data.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return data
}

@MainActor public func renderCatalog(_ entries: [CatalogEntry]) {
    let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
    guard args.count >= 2 else { print("gebruik: render <ontwerp/schermen> <uitvoer> [naam] [--licht]"); exit(2) }
    let light = CommandLine.arguments.contains("--licht")
    let designs = URL(fileURLWithPath: args[args.startIndex]), out = URL(fileURLWithPath: args[args.startIndex + 1])
    let filter = args.count > 2 ? args[args.startIndex + 2] : nil
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    VSFont.register()

    for entry in entries where filter == nil || entry.id.localizedCaseInsensitiveContains(filter!) {
        let folder = entry.folder ?? (light ? "licht" : "donker")
        let designURL = designs.appendingPathComponent(folder).appendingPathComponent(entry.id + ".png")
        guard let design = load(designURL) else {
            // Nog geen ontwerp: teken het scherm op 390 breed en zo hoog als het wordt. Dat is dan het ontwerp.
            let fresh = ImageRenderer(content: entry.view.frame(width: 390).frame(minHeight: 844).fixedSize(horizontal: false, vertical: true)
                .environment(\.vsStatic, true).environment(\.colorScheme, light ? .light : .dark).environment(\.locale, Locale(identifier: "en")))
            fresh.scale = 2
            if let image = fresh.cgImage { save(image, out.appendingPathComponent(entry.id + (light ? "-licht" : "") + ".png")) }
            print("\(entry.id): geen ontwerp op \(designURL.path), wel getekend")
            continue
        }
        let w = design.width, h = design.height
        let view = entry.view
            .frame(width: CGFloat(w) / 2, height: CGFloat(h) / 2)
            .environment(\.vsStatic, true)
            .environment(\.colorScheme, light ? .light : .dark)
            .environment(\.locale, Locale(identifier: "en"))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let ours = renderer.cgImage else { print("\(entry.id): tekenen mislukt"); continue }
        let suffix = light ? "-licht" : ""
        save(ours, out.appendingPathComponent(entry.id + suffix + ".png"))

        let a = pixels(design, w, h), b = pixels(ours, w, h)
        var diff = [UInt8](repeating: 255, count: w * h * 4)
        var sum = 0, off = 0
        var rows = [Int](repeating: 0, count: h)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let d = max(abs(Int(a[i]) - Int(b[i])), abs(Int(a[i+1]) - Int(b[i+1])), abs(Int(a[i+2]) - Int(b[i+2])))
                sum += d
                if d > 40 { off += 1; rows[y] += 1 }
                let v = UInt8(min(255, d * 3))
                diff[i] = v; diff[i+1] = v / 4; diff[i+2] = v / 4
            }
        }
        // Naast elkaar: ontwerp, ons scherm, verschil.
        let ctx = CGContext(data: nil, width: w * 3 + 40, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w * 3 + 40, height: h))
        ctx.draw(design, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(ours, in: CGRect(x: w + 20, y: 0, width: w, height: h))
        let diffImage = diff.withUnsafeMutableBytes { buf -> CGImage? in
            CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
        if let diffImage { ctx.draw(diffImage, in: CGRect(x: 2 * w + 40, y: 0, width: w, height: h)) }
        if let side = ctx.makeImage() { save(side, out.appendingPathComponent(entry.id + suffix + "-naast.png")) }

        // Waar zit het verschil? Stroken van 40 beeldpunten (20 punten) met de meeste afwijking.
        var bands: [(Int, Int)] = []
        var y = 0
        while y < h { bands.append((y / 2, rows[y..<min(h, y + 40)].reduce(0, +))); y += 40 }
        let worst = bands.filter { $0.1 > w / 2 }.sorted { $0.1 > $1.1 }.prefix(6).sorted { $0.0 < $1.0 }
            .map { "y\($0.0)" }.joined(separator: " ")
        let pct = Double(off) / Double(w * h) * 100
        print(String(format: "%@%@: gemiddeld verschil %.2f, %.2f%% van de beeldpunten wijkt af%@", entry.id, suffix,
                     Double(sum) / Double(w * h), pct, worst.isEmpty ? "" : " (vooral rond \(worst))"))
    }
}
#endif
