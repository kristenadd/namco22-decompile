// logo_icon.swift LOGO.png OUT.png [--macos] [--colors RRGGBB,RRGGBB | --logo-colors] [--print-colors] -- an app icon drawn from a game's logo (packaging/steamgriddb.py builds and
// runs it; CoreGraphics only, so any Mac with Xcode has what it needs).
//
// 1024 x 1024: the logo, fitted into the middle with room around it, on the set's shared pink gradient (Ace Driver's,
// #f0cccf to #cc8d92), so the games read as one collection. Default: the full square, for iOS (the system rounds the
// corners). --macos: Apple's macOS shape instead, a rounded square of 824 px with a soft shadow on a transparent canvas,
// as the Dock expects. --colors: another gradient's top and bottom (light or dark is judged from them); --logo-colors: a
// gradient made from the logo's own colours instead (dark under a bright logo, light under a dark one);
// --print-colors: print the gradient used, as RRGGBB,RRGGBB.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: logo_icon LOGO.png OUT.png [--macos] [--colors RRGGBB,RRGGBB | --logo-colors] [--print-colors]") }
let macos = args.contains("--macos")
guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let logo = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fail("cannot read \(args[1])") }

// --- the logo's colour: the mean of its opaque pixels, read from a small copy -----------------------------------------
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let n = 64
var px = [UInt8](repeating: 0, count: n * n * 4)
let small = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: rgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
small.interpolationQuality = .high
small.draw(logo, in: CGRect(x: 0, y: 0, width: n, height: n))
var sr = 0.0, sg = 0.0, sb = 0.0, sw = 0.0, best = (0.0, 0.0, 0.0, -1.0)
var hist = [Int: (Double, Double, Double, Double)]()        // hue bucket -> summed colour, weighted by saturation
for i in stride(from: 0, to: px.count, by: 4) {
    let a = Double(px[i + 3]) / 255
    guard a > 0.5 else { continue }
    let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
    sr += r; sg += g; sb += b; sw += 1
    let mx = max(r, g, b), mn = min(r, g, b), sat = mx > 0 ? (mx - mn) / mx : 0
    guard sat > 0.35 && mx > 0.25 else { continue }
    var h = 0.0
    if mx == r { h = (g - b) / (mx - mn) } else if mx == g { h = 2 + (b - r) / (mx - mn) } else { h = 4 + (r - g) / (mx - mn) }
    let k = Int(((h < 0 ? h + 6 : h) / 6 * 12).rounded()) % 12
    let o = hist[k] ?? (0, 0, 0, 0)
    hist[k] = (o.0 + r * sat, o.1 + g * sat, o.2 + b * sat, o.3 + sat)
}
guard sw > 0 else { fail("\(args[1]) has no opaque pixels") }
for (_, v) in hist where v.3 > best.3 { best = (v.0 / v.3, v.1 / v.3, v.2 / v.3, v.3) }
let lum = 0.2126 * sr / sw + 0.7152 * sg / sw + 0.0722 * sb / sw      // how bright the logo is overall
// the tint: the logo's strongest hue if it has one, else a neutral blue-grey
let tint = best.3 > 0 ? (best.0, best.1, best.2) : (0.45, 0.5, 0.6)
let darkBg = lum > 0.33
func mix(_ t: (Double, Double, Double), _ k: Double, _ base: Double) -> CGColor {
    CGColor(colorSpace: rgb, components: [CGFloat(base + (t.0 - base) * k), CGFloat(base + (t.1 - base) * k),
                                         CGFloat(base + (t.2 - base) * k), 1])!
}
var top = darkBg ? mix(tint, 0.42, 0.10) : mix(tint, 0.18, 0.97)
var bottom = darkBg ? mix(tint, 0.16, 0.02) : mix(tint, 0.32, 0.80)
func hex(_ c: CGColor) -> String {
    c.components!.prefix(3).map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
}
var dark = darkBg
// every game's icon shares one gradient -- Ace Driver's (the logo's own colours were each game's, before) --
// unless --colors names another, or --logo-colors asks for the logo's own
let house = "f0cccf,cc8d92"
let spec = args.firstIndex(of: "--colors").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
           ?? (args.contains("--logo-colors") ? nil : house)
if let spec {
    let cs = spec.split(separator: ",").map { s -> CGColor in
        guard s.count == 6, let v = UInt32(s, radix: 16) else { fail("--colors wants RRGGBB,RRGGBB") }
        return CGColor(colorSpace: rgb, components: [CGFloat(v >> 16 & 255) / 255, CGFloat(v >> 8 & 255) / 255,
                                                     CGFloat(v & 255) / 255, 1])!
    }
    guard cs.count == 2 else { fail("--colors wants RRGGBB,RRGGBB") }
    (top, bottom) = (cs[0], cs[1])
    let l = (cs[0].components![0] + cs[0].components![1] + cs[0].components![2]) / 3
    dark = l < 0.5
}
if args.contains("--print-colors") { print("\(hex(top)),\(hex(bottom))") }

// --- the icon ------------------------------------------------------------------------------------------------------------
let S = 1024
let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high
let tile = macos ? CGRect(x: 100, y: 100, width: 824, height: 824) : CGRect(x: 0, y: 0, width: S, height: S)
let shape = CGPath(roundedRect: tile, cornerWidth: macos ? 185 : 0, cornerHeight: macos ? 185 : 0, transform: nil)
if macos {                                                    // the Dock's soft shadow under the tile
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(shape); ctx.setFillColor(bottom); ctx.fillPath()
    ctx.restoreGState()
}
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
let grad = CGGradient(colorsSpace: rgb, colors: [top, bottom] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
// a soft light behind the logo
let glow = CGGradient(colorsSpace: rgb, colors: [CGColor(gray: 1, alpha: dark ? 0.16 : 0.5), CGColor(gray: 1, alpha: 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: tile.midX, y: tile.midY), startRadius: 0,
                       endCenter: CGPoint(x: tile.midX, y: tile.midY), endRadius: tile.width * 0.55, options: [])
// the logo: as large as fits in 84% x 62% of the tile, centred
let bw = tile.width * 0.84, bh = tile.height * 0.62
let sc = min(bw / CGFloat(logo.width), bh / CGFloat(logo.height))
let lw = CGFloat(logo.width) * sc, lh = CGFloat(logo.height) * sc
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(gray: dark ? 0 : 0.3, alpha: dark ? 0.6 : 0.35))
ctx.draw(logo, in: CGRect(x: tile.midX - lw / 2, y: tile.midY - lh / 2, width: lw, height: lh))
ctx.restoreGState()

guard let img = ctx.makeImage(),
      let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fail("cannot write \(args[2])") }
CGImageDestinationAddImage(dst, img, nil)
guard CGImageDestinationFinalize(dst) else { fail("cannot write \(args[2])") }
