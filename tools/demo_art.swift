// demo_art.swift: draws the demo's pictures and video frames. Made-up scenes only: gradients, skylines, hills, sea,
// aurora, bokeh and simple motion graphics. No text, no letters, no logos of anything real.
//
// Build: swiftc -O demo_art.swift -o demo_art
//   demo_art logo   <mark> <hue> <out.png>                         a flat 400x400 channel mark (PNG, transparent corners)
//   demo_art still  <scene> <seed> <w> <h> <t> <out.jpg>           one picture of a scene at time t seconds
//   demo_art frames <scene> <seed> <w> <h> <fps> <seconds> <loop>  raw RGBA frames on stdout (for ffmpeg)
// Scenes: city, sea, hills, aurora, bokeh, pitch, globe, ribbons. A scene moves in cycles of <loop> seconds, so a clip
// <loop> seconds long joins up with itself.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct RNG {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 &+ 0x2545F4914F6CDD1D }
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func d() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func r(_ a: Double, _ b: Double) -> Double { a + (b - a) * d() }
    mutating func i(_ a: Int, _ b: Int) -> Int { a + Int(next() % UInt64(b - a + 1)) }
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func hsb(_ h: Double, _ s: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    let h6 = (h - floor(h)) * 6, i = Int(h6), f = h6 - Double(i)
    let p = b * (1 - s), q = b * (1 - s * f), t = b * (1 - s * (1 - f))
    let (r, g, bl): (Double, Double, Double) = [(b, t, p), (q, b, p), (p, b, t), (p, q, b), (t, p, b), (b, p, q)][i % 6]
    return CGColor(colorSpace: space, components: [r, g, bl, a])!
}

func rgb(_ hex: UInt32, _ a: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [Double((hex >> 16) & 255) / 255, Double((hex >> 8) & 255) / 255,
                                            Double(hex & 255) / 255, a])!
}

func mix(_ a: CGColor, _ b: CGColor, _ t: Double) -> CGColor {
    let x = a.components!, y = b.components!
    return CGColor(colorSpace: space, components: (0..<4).map { x[$0] + (y[$0] - x[$0]) * t })!
}

/// A y-down drawing context (origin top-left), as the frames are written top row first.
func context(_ w: Int, _ h: Int) -> CGContext {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(h))
    c.scaleBy(x: 1, y: -1)
    return c
}

func vertical(_ c: CGContext, _ rect: CGRect, _ colors: [CGColor], _ locations: [CGFloat]) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
    c.saveGState(); c.clip(to: rect)
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()
}

func glow(_ c: CGContext, _ x: Double, _ y: Double, _ radius: Double, _ color: CGColor, core: CGFloat = 0) {
    let g = CGGradient(colorsSpace: space, colors: [color, color, color.copy(alpha: 0)!] as CFArray, locations: [0, core, 1])!
    c.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0,
                         endCenter: CGPoint(x: x, y: y), endRadius: radius, options: [])
}

/// A soft out-of-focus light: a flat disc with a faint brighter rim, as a lens draws one.
func bokehDisc(_ c: CGContext, _ x: Double, _ y: Double, _ r: Double, _ color: CGColor) {
    c.setFillColor(color)
    c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    c.setStrokeColor(color.copy(alpha: min(1, color.alpha * 1.6))!)
    c.setLineWidth(max(1, r * 0.06))
    c.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}

func vignette(_ c: CGContext, _ w: Double, _ h: Double, _ strength: Double) {
    let g = CGGradient(colorsSpace: space, colors: [rgb(0, 0), rgb(0, strength)] as CFArray, locations: [0.5, 1])!
    c.drawRadialGradient(g, startCenter: CGPoint(x: w / 2, y: h / 2), startRadius: 0,
                         endCenter: CGPoint(x: w / 2, y: h / 2), endRadius: hypot(w, h) / 2, options: [.drawsAfterEndLocation])
}

// MARK: - Palettes

struct Palette {
    var skyTop: CGColor, skyMid: CGColor, horizon: CGColor, sun: CGColor, far: CGColor, near: CGColor, light: CGColor
}

let palettes: [Palette] = [
    // 0 dusk: violet to amber
    Palette(skyTop: rgb(0x1B1440), skyMid: rgb(0x6B2F6B), horizon: rgb(0xF29A5B), sun: rgb(0xFFD9A0),
            far: rgb(0x3A2552), near: rgb(0x150E26), light: rgb(0xFFC870)),
    // 1 night: navy and teal
    Palette(skyTop: rgb(0x050B1E), skyMid: rgb(0x0E2446), horizon: rgb(0x1F5C73), sun: rgb(0xE8F2FF),
            far: rgb(0x0F2438), near: rgb(0x040A14), light: rgb(0xFFE3A3)),
    // 2 dawn: rose and gold
    Palette(skyTop: rgb(0x2E4A7D), skyMid: rgb(0xC98BA6), horizon: rgb(0xFFD6A5), sun: rgb(0xFFF3D6),
            far: rgb(0x7D6C93), near: rgb(0x3B3657), light: rgb(0xFFE7B8)),
    // 3 deep sea: blue-green
    Palette(skyTop: rgb(0x0B2A4A), skyMid: rgb(0x2D7A9A), horizon: rgb(0x9FE0D8), sun: rgb(0xFFFBE8),
            far: rgb(0x1E5470), near: rgb(0x0A2232), light: rgb(0xFFF1C2)),
    // 4 ember: red-orange night
    Palette(skyTop: rgb(0x1A0A12), skyMid: rgb(0x5C1A2B), horizon: rgb(0xE0633A), sun: rgb(0xFFC07A),
            far: rgb(0x3D1420), near: rgb(0x12060B), light: rgb(0xFFB45E)),
    // 5 mint day: soft greens
    Palette(skyTop: rgb(0x3F7FA8), skyMid: rgb(0x8FC6D6), horizon: rgb(0xE9F3D9), sun: rgb(0xFFFFF2),
            far: rgb(0x5E8F7A), near: rgb(0x2C5446), light: rgb(0xFFF6D0)),
    // 6 plum: purple-pink
    Palette(skyTop: rgb(0x150A24), skyMid: rgb(0x47205E), horizon: rgb(0xC0569A), sun: rgb(0xFFD0EA),
            far: rgb(0x2E1745), near: rgb(0x0E0618), light: rgb(0xFFD3F0)),
    // 7 winter: grey-blue
    Palette(skyTop: rgb(0x26324A), skyMid: rgb(0x6F85A6), horizon: rgb(0xD6E0EC), sun: rgb(0xFFFFFF),
            far: rgb(0x8796AE), near: rgb(0x3A465C), light: rgb(0xFFF0C8)),
]

// MARK: - Scene parts (all tile horizontally, so they can scroll forever)

struct Building { var x: Double, w: Double, h: Double, windows: [(CGRect, Double, Int)] }

func makeSkyline(_ rng: inout RNG, tile: Double, minH: Double, maxH: Double, windowsOn: Double) -> [Building] {
    var out: [Building] = []
    var x = 0.0
    while x < tile {
        let bw = rng.r(0.025, 0.07) * tile, bh = rng.r(minH, maxH)
        var wins: [(CGRect, Double, Int)] = []
        if rng.d() < windowsOn {
            let cols = max(1, Int(bw / 9)), rows = max(1, Int(bh / 12))
            for r in 0..<rows { for k in 0..<cols where rng.d() < 0.35 {
                wins.append((CGRect(x: 3 + Double(k) * 9, y: 6 + Double(r) * 12, width: 4, height: 5), rng.r(0, 6.28), rng.i(1, 5)))
            } }
        }
        out.append(Building(x: x, w: bw, h: bh, windows: wins))
        x += bw + rng.r(-0.01, 0.012) * tile
    }
    return out
}

func drawSkyline(_ c: CGContext, _ b: [Building], tile: Double, offset: Double, baseY: Double, scale: Double,
                 color: CGColor, light: CGColor?, phase: Double, width: Double) {
    var start = -offset.truncatingRemainder(dividingBy: tile)
    if start > 0 { start -= tile }
    while start < width {
        c.setFillColor(color)
        for s in b {
            let x = start + s.x
            if x > width || x + s.w < 0 { continue }
            c.fill(CGRect(x: x, y: baseY - s.h * scale, width: s.w, height: s.h * scale + 2))
        }
        if let light = light {
            c.setFillColor(light)
            for s in b {
                let x = start + s.x
                if x > width || x + s.w < 0 { continue }
                for (r, ph, n) in s.windows where sin(Double(n) * phase + ph) > -0.75 {
                    let wy = baseY - s.h * scale + r.minY * scale
                    if wy > baseY - 4 { continue }
                    c.fill(CGRect(x: x + r.minX, y: wy, width: r.width * max(0.7, scale), height: r.height * max(0.7, scale)))
                }
            }
        }
        start += tile
    }
}

/// A hill line: sum of sines with whole numbers of waves across the tile, so it repeats exactly.
struct Ridge { var waves: [(Int, Double, Double)] }

func makeRidge(_ rng: inout RNG, _ count: Int, _ amp: Double) -> Ridge {
    Ridge(waves: (0..<count).map { k in (rng.i(1 + k * 2, 3 + k * 4), amp / Double(k + 1) * rng.r(0.6, 1.0), rng.r(0, 6.28)) })
}

func drawRidge(_ c: CGContext, _ r: Ridge, tile: Double, offset: Double, baseY: Double, width: Double, height: Double,
               fill: CGColor, top: CGColor? = nil) {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: height))
    var x = 0.0
    while x <= width + 8 {
        let u = (x + offset) / tile * 2 * .pi
        var y = baseY
        for (n, a, p) in r.waves { y -= a * sin(Double(n) * u + p) }
        path.addLine(to: CGPoint(x: x, y: y))
        x += 8
    }
    path.addLine(to: CGPoint(x: width + 8, y: height))
    path.closeSubpath()
    c.addPath(path)
    if let top = top {
        c.saveGState(); c.clip()
        let g = CGGradient(colorsSpace: space, colors: [top, fill] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: baseY - 80), end: CGPoint(x: 0, y: baseY + 160),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    } else {
        c.setFillColor(fill); c.fillPath()
    }
}

struct Particle { var x: Double, y: Double, r: Double, laps: Int, bob: Double, ph: Double, color: CGColor }

func makeParticles(_ rng: inout RNG, _ n: Int, _ colors: [CGColor], rMin: Double, rMax: Double, alpha: (Double, Double)) -> [Particle] {
    (0..<n).map { _ in
        let col = colors[rng.i(0, colors.count - 1)]
        return Particle(x: rng.d(), y: rng.d(), r: rng.r(rMin, rMax), laps: rng.i(1, 2), bob: rng.r(0.005, 0.03),
                        ph: rng.r(0, 6.28), color: col.copy(alpha: rng.r(alpha.0, alpha.1))!)
    }
}

/// Particles drift across (dx = whole laps per loop) and bob, so they're back where they started after a loop.
func drawParticles(_ c: CGContext, _ ps: [Particle], w: Double, h: Double, phase: Double, upward: Bool = false, soft: Bool) {
    for p in ps {
        var x = p.x, y = p.y
        let move = Double(p.laps) * phase / (2 * .pi)
        if upward { y = (p.y - move * 0.5).truncatingRemainder(dividingBy: 1); if y < 0 { y += 1 }; x += p.bob * sin(phase * Double(p.laps) + p.ph) }
        else { x = (p.x + move * 0.25).truncatingRemainder(dividingBy: 1); y += p.bob * sin(phase * Double(p.laps) * 2 + p.ph) }
        let px = x * (w + 2 * p.r * w) - p.r * w, py = y * (h + 2 * p.r * w) - p.r * w
        if soft { glow(c, px, py, p.r * w, p.color, core: 0.25) } else { bokehDisc(c, px, py, p.r * w, p.color) }
    }
}

struct Star { var x: Double, y: Double, r: Double, ph: Double, n: Int }

func drawStars(_ c: CGContext, _ stars: [Star], w: Double, h: Double, phase: Double, maxY: Double) {
    for s in stars where s.y * h < maxY {
        let a = 0.45 + 0.4 * sin(Double(s.n) * phase + s.ph)
        c.setFillColor(rgb(0xFFFFFF, a))
        c.fillEllipse(in: CGRect(x: s.x * w - s.r, y: s.y * h - s.r, width: 2 * s.r, height: 2 * s.r))
    }
}

// MARK: - Scenes

final class Scene {
    let kind: String, seed: UInt64, w: Double, h: Double, pal: Palette
    var rng: RNG
    var sky1: [Building] = [], sky2: [Building] = [], sky3: [Building] = []
    var ridges: [Ridge] = []
    var parts: [Particle] = [], parts2: [Particle] = []
    var stars: [Star] = []
    let tile: Double
    let hue: Double

    init(_ kind: String, _ seed: UInt64, _ w: Double, _ h: Double) {
        self.kind = kind; self.seed = seed; self.w = w; self.h = h
        rng = RNG(seed &+ UInt64(kind.utf8.reduce(0) { $0 &* 31 &+ Int($1) }))
        let paletteFor: [String: [Int]] = ["city": [0, 1, 4, 6, 2], "sea": [3, 0, 2, 1], "hills": [2, 5, 7, 0],
                                            "aurora": [1, 6], "bokeh": [4, 6, 0, 1], "pitch": [1], "globe": [1], "ribbons": [4]]
        let choices = paletteFor[kind] ?? [1]
        pal = palettes[choices[Int(seed % UInt64(choices.count))]]
        tile = max(w, h) * 1.6
        hue = rng.d()
        let u = min(w, h)
        sky1 = makeSkyline(&rng, tile: tile, minH: u * 0.10, maxH: u * 0.30, windowsOn: 0.0)
        sky2 = makeSkyline(&rng, tile: tile, minH: u * 0.12, maxH: u * 0.42, windowsOn: 0.8)
        sky3 = makeSkyline(&rng, tile: tile, minH: u * 0.05, maxH: u * 0.22, windowsOn: 0.9)
        ridges = (0..<4).map { k in makeRidge(&rng, 4, u * (0.10 - Double(k) * 0.015)) }
        parts = makeParticles(&rng, 26, [pal.light, pal.sun, pal.horizon], rMin: 0.01, rMax: 0.05, alpha: (0.10, 0.30))
        parts2 = makeParticles(&rng, 40, [pal.light, pal.sun], rMin: 0.002, rMax: 0.006, alpha: (0.5, 0.9))
        stars = (0..<160).map { _ in Star(x: rng.d(), y: rng.d(), r: rng.r(0.6, 1.8) * u / 720, ph: rng.r(0, 6.28), n: rng.i(1, 6)) }
    }

    /// phase: 0..2π over one loop; drift: 0..1 over one loop.
    func draw(_ c: CGContext, phase: Double) {
        let drift = phase / (2 * .pi)
        switch kind {
        case "city": city(c, phase, drift)
        case "sea": sea(c, phase, drift)
        case "hills": hills(c, phase, drift)
        case "aurora": aurora(c, phase, drift)
        case "bokeh": bokeh(c, phase, drift)
        case "pitch": pitch(c, phase, drift)
        case "globe": globe(c, phase, drift)
        case "ribbons": ribbons(c, phase, drift)
        default: fatalError("unknown scene \(kind)")
        }
    }

    var portrait: Bool { h > w }

    func city(_ c: CGContext, _ phase: Double, _ drift: Double) {
        let horizonY = h * (portrait ? 0.66 : 0.70)
        vertical(c, CGRect(x: 0, y: 0, width: w, height: horizonY), [pal.skyTop, pal.skyMid, pal.horizon], [0, 0.55, 1])
        drawStars(c, stars, w: w, h: h, phase: phase, maxY: horizonY * 0.45)
        let sx = w * (portrait ? 0.62 : 0.70), sy = horizonY - h * (portrait ? 0.36 : 0.42)
        glow(c, sx, sy, min(w, h) * 0.55, pal.sun.copy(alpha: 0.35)!)
        glow(c, sx, sy, min(w, h) * 0.075, pal.sun, core: 0.85)
        drawSkyline(c, sky1, tile: tile, offset: drift * tile, baseY: horizonY, scale: 1.25, color: mix(pal.far, pal.horizon, 0.25),
                    light: nil, phase: phase, width: w)
        drawSkyline(c, sky2, tile: tile, offset: drift * tile * 2, baseY: horizonY, scale: 1.0, color: pal.far,
                    light: pal.light.copy(alpha: 0.75), phase: phase, width: w)
        drawSkyline(c, sky3, tile: tile, offset: drift * tile * 3, baseY: horizonY, scale: 1.0, color: pal.near,
                    light: pal.light.copy(alpha: 0.9), phase: phase, width: w)
        // the river: dark water with the lights' reflections broken into ripples
        vertical(c, CGRect(x: 0, y: horizonY, width: w, height: h - horizonY), [mix(pal.near, pal.horizon, 0.25), pal.near], [0, 1])
        var y = horizonY + 3, k = 0
        while y < h {
            let len = w * 0.05 * (1 + (y - horizonY) / h * 3)
            var x = (sin(Double(k) * 1.7) * 0.5 + 0.5) * len - len + (drift * Double(k % 3 + 1)).truncatingRemainder(dividingBy: 1) * len * 2
            let a = 0.10 + 0.15 * (0.5 + 0.5 * sin(phase * Double(k % 4 + 1) + Double(k)))
            c.setFillColor(pal.light.copy(alpha: a)!)
            while x < w { c.fill(CGRect(x: x, y: y, width: len * 0.45, height: 1.5)); x += len * 2 }
            y += 4 + (y - horizonY) * 0.08; k += 1
        }
        glow(c, sx, horizonY + (h - horizonY) * 0.35, min(w, h) * 0.22, pal.sun.copy(alpha: 0.18)!)
        drawParticles(c, Array(parts.prefix(10)).map { var p = $0; p.r *= 0.6; p.color = p.color.copy(alpha: p.color.alpha * 0.5)!; return p },
                      w: w, h: h, phase: phase, soft: false)
        vignette(c, w, h, 0.45)
    }

    func sea(_ c: CGContext, _ phase: Double, _ drift: Double) {
        let horizonY = h * (portrait ? 0.56 : 0.58)
        vertical(c, CGRect(x: 0, y: 0, width: w, height: horizonY), [pal.skyTop, pal.skyMid, pal.horizon], [0, 0.6, 1])
        drawStars(c, stars, w: w, h: h, phase: phase, maxY: horizonY * 0.35)
        // clouds: long soft bands drifting
        for k in 0..<5 {
            let cy = horizonY * (0.25 + Double(k) * 0.12)
            let cx = ((Double(k) * 0.37 + drift * Double(k % 2 + 1)).truncatingRemainder(dividingBy: 1)) * (w * 1.6) - w * 0.3
            c.saveGState()
            c.translateBy(x: cx, y: cy); c.scaleBy(x: 4, y: 1)
            glow(c, 0, 0, h * 0.09, mix(pal.horizon, pal.sun, 0.4).copy(alpha: 0.28)!)
            c.restoreGState()
        }
        let sx = w * 0.5, sy = horizonY - h * 0.07
        glow(c, sx, sy, min(w, h) * 0.6, pal.sun.copy(alpha: 0.30)!)
        glow(c, sx, sy, min(w, h) * 0.08, pal.sun, core: 0.85)
        // far headland
        drawRidge(c, ridges[3], tile: tile, offset: 0, baseY: horizonY - h * 0.005, width: w, height: horizonY + 1,
                  fill: mix(pal.far, pal.horizon, 0.35))
        vertical(c, CGRect(x: 0, y: horizonY, width: w, height: h - horizonY), [mix(pal.horizon, pal.far, 0.5), pal.near], [0, 1])
        // the sun's path and wave glints
        var y = horizonY + 2, k = 0
        while y < h {
            let depth = (y - horizonY) / (h - horizonY)
            let spread = w * (0.05 + depth * 0.25)
            let n = 3 + Int(depth * 8)
            for j in 0..<n {
                let u = Double(j) / Double(n)
                let x = sx - spread + u * spread * 2 + sin(phase * Double(k % 3 + 1) + Double(j * 7 + k)) * spread * 0.08
                let a = 0.25 + 0.45 * (0.5 + 0.5 * sin(phase * Double((j + k) % 4 + 1) + Double(j)))
                c.setFillColor(pal.sun.copy(alpha: a * (1 - depth * 0.5))!)
                c.fill(CGRect(x: x, y: y, width: spread * 0.12, height: 1.5 + depth * 2))
            }
            c.setFillColor(pal.light.copy(alpha: 0.06)!)
            var x = (drift * Double(k % 2 + 1) * w).truncatingRemainder(dividingBy: w * 0.3) - w * 0.3
            while x < w { c.fill(CGRect(x: x, y: y, width: w * 0.12, height: 1.2)); x += w * 0.3 }
            y += 3 + depth * 14; k += 1
        }
        // a sailing boat, rocking
        let bx = w * (portrait ? 0.30 : 0.24), by = horizonY + h * 0.06
        c.saveGState()
        c.translateBy(x: bx, y: by + sin(phase * 4) * h * 0.003)
        c.rotate(by: sin(phase * 3) * 0.04)
        let s = min(w, h) * 0.10
        c.setFillColor(pal.near)
        c.move(to: CGPoint(x: -s * 0.6, y: 0)); c.addLine(to: CGPoint(x: s * 0.6, y: 0)); c.addLine(to: CGPoint(x: s * 0.45, y: s * 0.12))
        c.addLine(to: CGPoint(x: -s * 0.45, y: s * 0.12)); c.closePath(); c.fillPath()
        c.move(to: CGPoint(x: -s * 0.02, y: -s * 1.1)); c.addLine(to: CGPoint(x: -s * 0.02, y: -s * 0.05))
        c.addLine(to: CGPoint(x: -s * 0.5, y: -s * 0.05)); c.closePath(); c.fillPath()
        c.move(to: CGPoint(x: s * 0.03, y: -s * 0.95)); c.addLine(to: CGPoint(x: s * 0.03, y: -s * 0.05))
        c.addLine(to: CGPoint(x: s * 0.42, y: -s * 0.05)); c.closePath(); c.fillPath()
        c.restoreGState()
        drawParticles(c, parts2, w: w, h: horizonY / h * h * 0.8, phase: phase, soft: true)
        vignette(c, w, h, 0.4)
    }

    func hills(_ c: CGContext, _ phase: Double, _ drift: Double) {
        let horizonY = h * (portrait ? 0.55 : 0.52)
        vertical(c, CGRect(x: 0, y: 0, width: w, height: h), [pal.skyTop, pal.skyMid, pal.horizon], [0, 0.45, 0.8])
        let sx = w * 0.34, sy = horizonY - h * 0.12 + sin(phase) * h * 0.01
        glow(c, sx, sy, min(w, h) * 0.7, pal.sun.copy(alpha: 0.35)!)
        glow(c, sx, sy, min(w, h) * 0.07, pal.sun, core: 0.85)
        for k in 0..<6 {   // clouds
            let cy = horizonY * (0.18 + Double(k) * 0.09)
            let cx = ((Double(k) * 0.29 + drift * Double(k % 2 + 1)).truncatingRemainder(dividingBy: 1)) * (w * 1.8) - w * 0.4
            c.saveGState(); c.translateBy(x: cx, y: cy); c.scaleBy(x: 3.2, y: 1)
            glow(c, 0, 0, h * 0.08, pal.light.copy(alpha: 0.30)!)
            c.restoreGState()
        }
        let layers: [(CGColor, Double, Double)] = [
            (mix(pal.far, pal.horizon, 0.55), 0.00, 1), (mix(pal.far, pal.horizon, 0.25), 0.07, 2),
            (pal.far, 0.16, 3), (pal.near, 0.30, 4)]
        for (k, (col, dy, speed)) in layers.enumerated() {
            let base = horizonY + h * dy
            drawRidge(c, ridges[k], tile: tile, offset: drift * tile * speed, baseY: base, width: w, height: h,
                      fill: col, top: mix(col, pal.horizon, 0.18))
            // mist between the layers
            vertical(c, CGRect(x: 0, y: base - h * 0.02, width: w, height: h * 0.08),
                     [pal.horizon.copy(alpha: 0)!, pal.horizon.copy(alpha: 0.18)!, pal.horizon.copy(alpha: 0)!], [0, 0.5, 1])
        }
        // birds: small chevrons crossing slowly
        c.setStrokeColor(pal.near.copy(alpha: 0.8)!); c.setLineWidth(max(1.5, min(w, h) / 400)); c.setLineCap(.round)
        for k in 0..<5 {
            let bx = ((0.1 + Double(k) * 0.07 + drift).truncatingRemainder(dividingBy: 1)) * (w * 1.4) - w * 0.2
            let by = horizonY * (0.35 + Double(k % 3) * 0.06) + sin(phase * 6 + Double(k)) * h * 0.01
            let s = min(w, h) * 0.012, flap = 0.5 + 0.5 * sin(phase * 40 + Double(k) * 2)
            c.move(to: CGPoint(x: bx - s, y: by - s * flap * 0.6)); c.addLine(to: CGPoint(x: bx, y: by))
            c.addLine(to: CGPoint(x: bx + s, y: by - s * flap * 0.6)); c.strokePath()
        }
        vignette(c, w, h, 0.35)
    }

    func aurora(_ c: CGContext, _ phase: Double, _ drift: Double) {
        let horizonY = h * (portrait ? 0.70 : 0.74)
        vertical(c, CGRect(x: 0, y: 0, width: w, height: h), [rgb(0x02040C), pal.skyTop, pal.skyMid], [0, 0.5, 1])
        drawStars(c, stars, w: w, h: h, phase: phase, maxY: horizonY)
        let colors = [rgb(0x3DFFB0), rgb(0x46C9FF), rgb(0xB46BFF)]
        for band in 0..<3 {
            let col = colors[band]
            let baseY = horizonY * (0.42 + Double(band) * 0.1)
            var x = -10.0
            while x < w + 10 {
                let u = x / w * 2 * .pi
                let y = baseY + sin(u * 1.0 + phase + Double(band)) * h * 0.06 + sin(u * 2.0 - phase * 2 + Double(band) * 2) * h * 0.03
                let tall = h * (0.12 + 0.10 * (0.5 + 0.5 * sin(u * 3.0 + phase * 3 + Double(band))))
                let a = 0.10 + 0.12 * (0.5 + 0.5 * sin(u * 5.0 - phase * 2 + Double(band) * 3))
                let g = CGGradient(colorsSpace: space, colors: [col.copy(alpha: 0)!, col.copy(alpha: a)!, col.copy(alpha: 0)!] as CFArray,
                                   locations: [0, 0.75, 1])!
                c.saveGState(); c.clip(to: CGRect(x: x, y: y - tall, width: 4, height: tall + h * 0.03))
                c.drawLinearGradient(g, start: CGPoint(x: 0, y: y - tall), end: CGPoint(x: 0, y: y + h * 0.03), options: [])
                c.restoreGState()
                x += 3
            }
        }
        drawRidge(c, ridges[1], tile: tile, offset: drift * tile, baseY: horizonY, width: w, height: h, fill: mix(pal.far, rgb(0x000000), 0.35))
        drawRidge(c, ridges[3], tile: tile, offset: drift * tile * 2, baseY: horizonY + h * 0.09, width: w, height: h, fill: rgb(0x03060E))
        // pines along the front hill
        c.setFillColor(rgb(0x02060C))
        var x = -(drift * tile * 3).truncatingRemainder(dividingBy: 37)
        var k = 0
        while x < w + 40 {
            let th = h * (0.07 + 0.05 * (0.5 + 0.5 * sin(Double(k) * 2.3)))
            let by = h * 0.97
            c.move(to: CGPoint(x: x, y: by - th)); c.addLine(to: CGPoint(x: x + th * 0.22, y: by)); c.addLine(to: CGPoint(x: x - th * 0.22, y: by))
            c.closePath(); c.fillPath()
            x += 37; k += 1
        }
        c.fill(CGRect(x: 0, y: h * 0.965, width: w, height: h * 0.04))
        vignette(c, w, h, 0.35)
    }

    func bokeh(_ c: CGContext, _ phase: Double, _ drift: Double) {
        vertical(c, CGRect(x: 0, y: 0, width: w, height: h), [pal.skyTop, pal.skyMid, pal.horizon], [0, 0.5, 1])
        glow(c, w * (0.3 + 0.1 * sin(phase)), h * 0.75, max(w, h) * 0.6, pal.horizon.copy(alpha: 0.35)!)
        glow(c, w * (0.8 + 0.05 * cos(phase)), h * 0.25, max(w, h) * 0.45, pal.skyMid.copy(alpha: 0.5)!)
        drawParticles(c, parts, w: w, h: h, phase: phase, upward: true, soft: false)
        drawParticles(c, parts2, w: w, h: h, phase: phase, upward: true, soft: true)
        // a few big near lights, out of focus
        for k in 0..<5 {
            let x = w * (0.15 + Double(k) * 0.18) + sin(phase * Double(k % 2 + 1) + Double(k)) * w * 0.03
            let y = h * (0.3 + 0.35 * (0.5 + 0.5 * sin(Double(k) * 2.1 + phase)))
            bokehDisc(c, x, y, min(w, h) * (0.10 + 0.03 * Double(k % 3)), pal.light.copy(alpha: 0.07 + 0.03 * Double(k % 2))!)
        }
        vignette(c, w, h, 0.5)
    }

    func pitch(_ c: CGContext, _ phase: Double, _ drift: Double) {
        let top = h * 0.36
        vertical(c, CGRect(x: 0, y: 0, width: w, height: top), [rgb(0x050812), rgb(0x0E1A33), rgb(0x1E3A5C)], [0, 0.7, 1])
        // floodlight towers and their glow
        for (k, fx) in [0.08, 0.34, 0.66, 0.92].enumerated() {
            let fy = top * 0.30 + Double(k % 2) * top * 0.06
            glow(c, w * fx, fy, min(w, h) * 0.32, rgb(0xDDEBFF, 0.20))
            for j in 0..<6 { glow(c, w * fx + Double(j - 3) * min(w, h) * 0.014, fy, min(w, h) * 0.015, rgb(0xF6FAFF, 0.95), core: 0.4) }
        }
        // the stand: a dark band with crowd specks
        vertical(c, CGRect(x: 0, y: top * 0.62, width: w, height: top * 0.38), [rgb(0x0B1220), rgb(0x141D2E)], [0, 1])
        var rng2 = RNG(seed)
        for _ in 0..<900 {
            let x = rng2.d() * w, y = top * 0.64 + rng2.d() * top * 0.34
            let a = 0.15 + 0.25 * (0.5 + 0.5 * sin(phase * Double(rng2.i(1, 4)) + rng2.r(0, 6.28)))
            c.setFillColor(hsb(rng2.d(), 0.35, 0.9, a))
            c.fill(CGRect(x: x, y: y, width: 2, height: 2))
        }
        // the grass: mown stripes in perspective, rolling towards us
        let horizon = top, vx = w * 0.5, vy = top - h * 0.9
        let stripes = 14
        for s in -1..<stripes {
            let u0 = (Double(s) + drift * 2).truncatingRemainder(dividingBy: Double(stripes))
            func yAt(_ u: Double) -> Double { horizon + (h - horizon) * pow(u / Double(stripes), 1.6) }
            let y0 = yAt(max(0, u0)), y1 = yAt(min(Double(stripes), u0 + 1))
            c.setFillColor((s & 1) == 0 ? rgb(0x2E7D3A) : rgb(0x27702F))
            c.fill(CGRect(x: 0, y: y0, width: w, height: max(0, y1 - y0)))
        }
        vertical(c, CGRect(x: 0, y: horizon, width: w, height: h - horizon), [rgb(0x000000, 0.35), rgb(0x000000, 0)], [0, 0.5])
        // white lines: touchline, halfway line and centre circle, slowly panning
        c.setStrokeColor(rgb(0xF2F6F2, 0.85)); c.setLineWidth(max(2, h / 300))
        let pan = sin(phase) * w * 0.12
        func proj(_ x: Double, _ z: Double) -> CGPoint {   // x across (-1..1), z depth 0 near .. 1 far
            let y = horizon + (h - horizon) * pow(1 - z, 1.6)
            let s = (y - vy) / (h - vy)
            return CGPoint(x: vx + (x * w * 0.9 + pan) * s, y: y)
        }
        c.move(to: proj(-1.4, 0.92)); c.addLine(to: proj(1.4, 0.92)); c.strokePath()
        c.move(to: proj(0, 0.92)); c.addLine(to: proj(0, -0.2)); c.strokePath()
        for i in 0...64 {
            let a = Double(i) / 64 * 2 * .pi
            let p = proj(cos(a) * 0.28, 0.42 + sin(a) * 0.17)
            if i == 0 { c.move(to: p) } else { c.addLine(to: p) }
        }
        c.strokePath()
        vignette(c, w, h, 0.4)
    }

    func globe(_ c: CGContext, _ phase: Double, _ drift: Double) {
        vertical(c, CGRect(x: 0, y: 0, width: w, height: h), [rgb(0x030A1F), rgb(0x0A2A5E), rgb(0x0D4A8A)], [0, 0.55, 1])
        // a faint grid sweeping across
        c.setStrokeColor(rgb(0x6FB6FF, 0.06)); c.setLineWidth(1)
        let step = min(w, h) / 12
        var gx = -(drift * step * 4).truncatingRemainder(dividingBy: step)
        while gx < w { c.move(to: CGPoint(x: gx, y: 0)); c.addLine(to: CGPoint(x: gx, y: h)); gx += step }
        var gy = 0.0
        while gy < h { c.move(to: CGPoint(x: 0, y: gy)); c.addLine(to: CGPoint(x: w, y: gy)); gy += step }
        c.strokePath()
        let cx = w * (portrait ? 0.5 : 0.62), cy = h * 0.47, R = min(w, h) * 0.32
        glow(c, cx, cy, R * 2.2, rgb(0x2F8BFF, 0.25))
        let disc = CGGradient(colorsSpace: space, colors: [rgb(0x1F6FD1, 0.55), rgb(0x0B2E66, 0.65)] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(disc, startCenter: CGPoint(x: cx - R * 0.3, y: cy - R * 0.3), startRadius: 0,
                             endCenter: CGPoint(x: cx, y: cy), endRadius: R, options: [])
        // meridians turning
        c.setLineWidth(max(1.2, R / 120))
        for k in 0..<12 {
            let a = Double(k) / 12 * .pi + phase / 4
            let rx = abs(cos(a)) * R
            let front = sin(a) > 0
            c.setStrokeColor(rgb(0x9FD3FF, front ? 0.55 : 0.18))
            c.strokeEllipse(in: CGRect(x: cx - rx, y: cy - R, width: 2 * rx, height: 2 * R))
        }
        for k in 1..<6 {   // parallels
            let lat = Double(k) / 6 * .pi - .pi / 2
            let ry = R * cos(lat), y = cy + R * sin(lat)
            c.setStrokeColor(rgb(0x9FD3FF, 0.4))
            c.strokeEllipse(in: CGRect(x: cx - ry, y: y - ry * 0.12, width: 2 * ry, height: ry * 0.24))
        }
        c.setStrokeColor(rgb(0xBFE3FF, 0.7)); c.setLineWidth(max(2, R / 80))
        c.strokeEllipse(in: CGRect(x: cx - R, y: cy - R, width: 2 * R, height: 2 * R))
        // orbiting rings with dashes and a bright point each
        for k in 0..<3 {
            let rr = R * (1.25 + Double(k) * 0.18), tilt = 0.28 + Double(k) * 0.08
            c.saveGState(); c.translateBy(x: cx, y: cy); c.rotate(by: -0.35 + Double(k) * 0.3)
            c.setStrokeColor(rgb(0x7CC4FF, 0.28)); c.setLineWidth(max(1, R / 160))
            c.setLineDash(phase: (k % 2 == 0 ? 1 : -1) * drift * 200 * Double(k + 1), lengths: [CGFloat(R / 10), CGFloat(R / 22)])
            c.strokeEllipse(in: CGRect(x: -rr, y: -rr * tilt, width: 2 * rr, height: 2 * rr * tilt))
            c.setLineDash(phase: 0, lengths: [])
            let a = phase * Double(k + 1) * (k % 2 == 0 ? 1 : -1) + Double(k)
            glow(c, cos(a) * rr, sin(a) * rr * tilt, R * 0.08, rgb(0xE6F4FF, 0.9), core: 0.15)
            c.restoreGState()
        }
        drawParticles(c, parts2, w: w, h: h, phase: phase, soft: true)
        vignette(c, w, h, 0.5)
    }

    func ribbons(_ c: CGContext, _ phase: Double, _ drift: Double) {
        vertical(c, CGRect(x: 0, y: 0, width: w, height: h), [rgb(0x0A0710), rgb(0x2A0F22), rgb(0x521A2C)], [0, 0.55, 1])
        glow(c, w * 0.75, h * 0.35, max(w, h) * 0.5, rgb(0xFF6A3D, 0.18))
        let cols = [rgb(0xFF5D73), rgb(0xFF9E5E), rgb(0xFFD27A), rgb(0xC26BFF), rgb(0x5EA8FF)]
        for k in 0..<10 {
            let col = cols[k % cols.count]
            let path = CGMutablePath()
            let base = h * (0.30 + Double(k) * 0.045)
            var first = true
            var x = -20.0
            while x <= w + 20 {
                let u = x / w * 2 * .pi
                let y = base + sin(u * 1.0 + phase + Double(k) * 0.4) * h * 0.10 + sin(u * 2.0 - phase * 2 + Double(k)) * h * 0.035
                if first { path.move(to: CGPoint(x: x, y: y)); first = false } else { path.addLine(to: CGPoint(x: x, y: y)) }
                x += 10
            }
            c.addPath(path)
            c.setStrokeColor(col.copy(alpha: 0.10)!); c.setLineWidth(h * 0.03); c.strokePath()
            c.addPath(path)
            c.setStrokeColor(col.copy(alpha: 0.55)!); c.setLineWidth(max(1.5, h / 400)); c.strokePath()
        }
        drawParticles(c, parts2, w: w, h: h, phase: phase, soft: true)
        vignette(c, w, h, 0.5)
    }
}

// MARK: - Logos: a flat plate with one white mark, no letters

func logo(_ mark: String, _ hue: Double) -> CGContext {
    let s = 400.0
    let c = context(400, 400)
    c.clear(CGRect(x: 0, y: 0, width: s, height: s))
    let plate = CGPath(roundedRect: CGRect(x: 24, y: 24, width: s - 48, height: s - 48), cornerWidth: 72, cornerHeight: 72, transform: nil)
    c.addPath(plate); c.saveGState(); c.clip()
    vertical(c, CGRect(x: 0, y: 0, width: s, height: s), [hsb(hue, 0.62, 0.86), hsb(hue + 0.03, 0.75, 0.62)], [0, 1])
    c.restoreGState()
    let white = rgb(0xFFFFFF)
    c.setFillColor(white); c.setStrokeColor(white); c.setLineCap(.round); c.setLineJoin(.round)
    let m = s / 2
    switch mark {
    case "star":   // a four-pointed north star with a small dot
        c.move(to: CGPoint(x: m, y: 92))
        c.addQuadCurve(to: CGPoint(x: 308, y: m), control: CGPoint(x: m + 18, y: m - 18))
        c.addQuadCurve(to: CGPoint(x: m, y: 308), control: CGPoint(x: m + 18, y: m + 18))
        c.addQuadCurve(to: CGPoint(x: 92, y: m), control: CGPoint(x: m - 18, y: m + 18))
        c.addQuadCurve(to: CGPoint(x: m, y: 92), control: CGPoint(x: m - 18, y: m - 18))
        c.fillPath()
        c.fillEllipse(in: CGRect(x: 272, y: 100, width: 26, height: 26))
    case "waves":  // a dot sending out rings to both sides
        c.fillEllipse(in: CGRect(x: m - 28, y: m - 28, width: 56, height: 56))
        c.setLineWidth(20)
        for r in [78.0, 128.0] {
            c.addArc(center: CGPoint(x: m, y: m), radius: r, startAngle: -.pi / 4, endAngle: .pi / 4, clockwise: false); c.strokePath()
            c.addArc(center: CGPoint(x: m, y: m), radius: r, startAngle: .pi * 3 / 4, endAngle: .pi * 5 / 4, clockwise: false); c.strokePath()
        }
    case "river":  // a bridge arch over two wavy lines
        c.setLineWidth(20)
        c.addArc(center: CGPoint(x: m, y: 236), radius: 92, startAngle: .pi, endAngle: 0, clockwise: false); c.strokePath()
        c.move(to: CGPoint(x: 86, y: 150)); c.addLine(to: CGPoint(x: 314, y: 150)); c.strokePath()
        for y in [262.0, 302.0] {
            c.move(to: CGPoint(x: 92, y: y))
            for k in 0..<4 { let x0 = 92 + Double(k) * 54
                c.addQuadCurve(to: CGPoint(x: x0 + 54, y: y), control: CGPoint(x: x0 + 27, y: y + (k % 2 == 0 ? -16 : 16))) }
            c.setLineWidth(14); c.strokePath()
        }
    case "ball":   // a ball with curved seams
        c.setLineWidth(18)
        c.strokeEllipse(in: CGRect(x: 100, y: 100, width: 200, height: 200))
        c.move(to: CGPoint(x: 118, y: 150)); c.addQuadCurve(to: CGPoint(x: 282, y: 150), control: CGPoint(x: m, y: 222)); c.strokePath()
        c.move(to: CGPoint(x: 118, y: 250)); c.addQuadCurve(to: CGPoint(x: 282, y: 250), control: CGPoint(x: m, y: 178)); c.strokePath()
    case "peaks":  // two mountain peaks
        c.move(to: CGPoint(x: 78, y: 300)); c.addLine(to: CGPoint(x: 168, y: 140)); c.addLine(to: CGPoint(x: 222, y: 232))
        c.addLine(to: CGPoint(x: 258, y: 176)); c.addLine(to: CGPoint(x: 322, y: 300)); c.closePath(); c.fillPath()
        c.setFillColor(hsb(hue, 0.62, 0.80))
        c.move(to: CGPoint(x: 168, y: 140)); c.addLine(to: CGPoint(x: 194, y: 186)); c.addLine(to: CGPoint(x: 168, y: 174))
        c.addLine(to: CGPoint(x: 146, y: 182)); c.closePath(); c.fillPath()
    case "bird":   // a kestrel's wings, in two strokes
        c.setLineWidth(26)
        c.move(to: CGPoint(x: 78, y: 170)); c.addQuadCurve(to: CGPoint(x: m, y: 236), control: CGPoint(x: 150, y: 160)); c.strokePath()
        c.move(to: CGPoint(x: m, y: 236)); c.addQuadCurve(to: CGPoint(x: 322, y: 150), control: CGPoint(x: 252, y: 150)); c.strokePath()
    case "leaf":   // a round fruit with a leaf
        c.fillEllipse(in: CGRect(x: 112, y: 150, width: 176, height: 166))
        c.move(to: CGPoint(x: 204, y: 152)); c.addQuadCurve(to: CGPoint(x: 268, y: 84), control: CGPoint(x: 210, y: 84))
        c.addQuadCurve(to: CGPoint(x: 204, y: 152), control: CGPoint(x: 268, y: 150)); c.fillPath()
        c.setStrokeColor(hsb(hue, 0.62, 0.78)); c.setLineWidth(10)
        c.move(to: CGPoint(x: 200, y: 160)); c.addLine(to: CGPoint(x: 200, y: 200)); c.strokePath()
    case "bells":  // a five-petal flower
        for k in 0..<5 {
            let ang = Double(k) / 5 * 2 * .pi - .pi / 2
            c.fillEllipse(in: CGRect(x: m + cos(ang) * 62 - 52, y: m + sin(ang) * 62 - 52, width: 104, height: 104))
        }
        c.setFillColor(hsb(hue, 0.62, 0.80))
        c.fillEllipse(in: CGRect(x: m - 34, y: m - 34, width: 68, height: 68))
    case "bars":   // sound bars
        for (k, hh) in [90.0, 170.0, 230.0, 150.0, 110.0].enumerated() {
            let x = 96 + Double(k) * 44
            let p = CGPath(roundedRect: CGRect(x: x, y: m - hh / 2, width: 28, height: hh), cornerWidth: 14, cornerHeight: 14, transform: nil)
            c.addPath(p); c.fillPath()
        }
    case "moon":   // a crescent with a small star
        c.addArc(center: CGPoint(x: 188, y: 206), radius: 112, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        c.addArc(center: CGPoint(x: 236, y: 172), radius: 96, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        c.fillPath(using: .evenOdd)
        c.fillEllipse(in: CGRect(x: 276, y: 270, width: 24, height: 24))
    default: fatalError("unknown mark \(mark)")
    }
    return c
}

// MARK: - Output

func write(_ c: CGContext, _ path: String, jpeg: Bool, quality: Double = 0.86) {
    let img = c.makeImage()!
    let type = (jpeg ? UTType.jpeg : UTType.png).identifier as CFString
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, type, 1, nil)!
    CGImageDestinationAddImage(dest, img, jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary : nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(path)") }
}

/// A little grain on stills only (the videos stay clean, so they compress well).
func grain(_ c: CGContext, _ amount: Int, seed: UInt64) {
    var rng = RNG(seed)
    let n = c.width * c.height, p = c.data!.bindMemory(to: UInt8.self, capacity: n * 4)
    let span = UInt64(2 * amount + 1)
    for i in 0..<n {
        let l = Int(rng.next() % span) - amount
        for k in 0..<3 { p[i * 4 + k] = UInt8(clamping: Int(p[i * 4 + k]) + l) }
    }
}

let a = CommandLine.arguments
guard a.count >= 2 else { fatalError("usage: see the top of demo_art.swift") }
switch a[1] {
case "logo":
    write(logo(a[2], Double(a[3])!), a[4], jpeg: false)
case "still":
    let (w, h) = (Int(a[4])!, Int(a[5])!)
    let scene = Scene(a[2], UInt64(a[3])!, Double(w), Double(h))
    let c = context(w, h)
    scene.draw(c, phase: Double(a[6])! / 60 * 2 * .pi)
    grain(c, 4, seed: UInt64(a[3])!)
    write(c, a[7], jpeg: true)
case "frames":
    let (w, h, fps, secs, loop) = (Int(a[4])!, Int(a[5])!, Int(a[6])!, Double(a[7])!, Double(a[8])!)
    let scene = Scene(a[2], UInt64(a[3])!, Double(w), Double(h))
    let c = context(w, h)
    let out = FileHandle.standardOutput
    let frames = Int(secs * Double(fps))
    for f in 0..<frames {
        c.saveGState()
        c.setFillColor(rgb(0)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        scene.draw(c, phase: Double(f) / Double(fps) / loop * 2 * .pi)
        c.restoreGState()
        out.write(Data(bytesNoCopy: c.data!, count: w * h * 4, deallocator: .none))
    }
default:
    fatalError("unknown command \(a[1])")
}
