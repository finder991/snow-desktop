// Snow for the macOS desktop.
// Build: swiftc -O Snow.swift -o Snow
//
// The simulation works in global CG coordinates: origin at the top-left
// of the main display, y grows downwards.

import Cocoa
import SpriteKit

let CELL: CGFloat = 3          // drift column width, pt
let WIN_INSET: CGFloat = 12    // keeps snow off rounded window corners
let WIN_CAP: CGFloat = 24
let GROUND_CAP: CGFloat = 52
let PAD: CGFloat = 4
let MAX_FLAKES = 3600

func rnd(_ a: CGFloat, _ b: CGFloat) -> CGFloat { .random(in: a...b) }

// MARK: - Model

enum Kind: UInt8 { case flake, clump, bokeh, powder, mist }

struct Flake {
    var x, y, vx, vy: CGFloat
    var depth: CGFloat          // 0 far, 1 near
    var phase: CGFloat
    var r: CGFloat
    var alpha: CGFloat
    var term: CGFloat           // terminal fall speed
    var kind: Kind
    var rot: CGFloat = 0
    var spin: CGFloat = 0
    var life: CGFloat = .infinity
    var mass: CGFloat
}

final class Pile {
    var h: [CGFloat]
    var lastRect: CGRect = .zero
    var lastSeen: TimeInterval = 0
    var version = 0
    var unsettled = true
    var cap: CGFloat = WIN_CAP
    init(n: Int) { h = Array(repeating: 0, count: max(n, 1)) }

    func touch() { version &+= 1; unsettled = true }

    func resize(_ n: Int) {
        let n = max(n, 1)
        guard n != h.count else { return }
        let old = h
        h = (0..<n).map { i in
            let p = CGFloat(i) / CGFloat(max(n - 1, 1)) * CGFloat(old.count - 1)
            let a = Int(p), b = min(a + 1, old.count - 1), t = p - CGFloat(a)
            return old[a] * (1 - t) + old[b] * t
        }
        touch()
    }

    // Snow slides off steep slopes; heights are capped.
    func relax(cap: CGFloat, roundEdges: Bool) {
        guard unsettled else { return }
        var moved: CGFloat = 0
        let n = h.count
        if n > 1 {
            for i in 1..<n {
                let d = h[i] - h[i - 1]
                if abs(d) > 0.7 {
                    let t = (abs(d) - 0.7) * 0.3
                    moved += t
                    if d > 0 { h[i] -= t; h[i - 1] += t } else { h[i] += t; h[i - 1] -= t }
                }
            }
        }
        if n > 2 {   // light diffusion keeps the surface soft
            var prev = h[0]
            for i in 1..<(n - 1) {
                let cur = h[i]
                let sm = cur + (prev + h[i + 1] - 2 * cur) * 0.035
                prev = cur
                moved += abs(sm - cur) * 0.2
                h[i] = sm
            }
        }
        for i in 0..<n {
            var m = cap
            if roundEdges { m = min(cap, CGFloat(min(i, n - 1 - i)) * 1.0 + 1.2) }
            if h[i] > m { moved += h[i] - m; h[i] = m }
            if h[i] < 0 { h[i] = 0 }
        }
        version &+= 1
        unsettled = moved > 0.02
    }

    func melt(_ amt: CGFloat) {
        var any = false
        for i in 0..<h.count where h[i] > 0 { h[i] = max(0, h[i] - amt); any = true }
        if any { touch() }
    }

    func add(at i: Int, _ amt: CGFloat) {
        let n = h.count
        guard i >= 0, i < n else { return }
        h[i] += amt * 0.5
        if i > 0 { h[i - 1] += amt * 0.25 } else { h[i] += amt * 0.25 }
        if i < n - 1 { h[i + 1] += amt * 0.25 } else { h[i] += amt * 0.25 }
        touch()
    }

    var maxH: CGFloat { h.max() ?? 0 }
}

struct Win { let id: Int; let rect: CGRect }

final class Sim {
    var screens: [CGRect] = []
    var grounds: [Pile] = []
    var wins: [Win] = []                // front to back
    var piles: [Int: Pile] = [:]
    var flakes: [Flake] = []
    var prevMouse: CGPoint?
    var t: CGFloat = 0
    var meltClock: CGFloat = 0
    var spawnedThisFrame = 0
    // 0 auto, 1 light, 2 snowfall, 3 blizzard
    var mode = UserDefaults.standard.integer(forKey: "weatherMode")
    var snow: CGFloat = 0.5          // density, 0...1
    var storm: CGFloat = 0           // blizzard strength, 0...1
    var windDir: CGFloat = 1
    var windDirTarget: CGFloat = 1
    var windMain: CGFloat = 5
    var mistCount = 0

    func updateWeather(dt: CGFloat) {
        var ts: CGFloat, tst: CGFloat
        switch mode {
        case 1: ts = 0.18; tst = 0
        case 2: ts = 0.6; tst = 0.12
        case 3: ts = 1; tst = 1
        default:
            // ~20 minute cycle: calm, snowfall, blizzard, calm
            let n = 0.5 + 0.5 * (0.62 * sin(2 * .pi * t / 1200 - 1.2) + 0.38 * sin(2 * .pi * t / 430 + 2))
            ts = 0.2 + 0.8 * n
            let x = max(0, min(1, (n - 0.6) / 0.3))
            tst = x * x * (3 - 2 * x)
        }
        let k: CGFloat = mode == 0 ? 0.07 : 0.6
        snow += (ts - snow) * min(1, k * dt)
        if storm < 0.03 && tst > 0.05 { windDirTarget = Bool.random() ? 1 : -1 }
        storm += (tst - storm) * min(1, k * 0.8 * dt)
        windDir += (windDirTarget - windDir) * min(1, 0.3 * dt)
        windMain = windDir * (5 + 260 * storm)
    }
    let myPID = Int(ProcessInfo.processInfo.processIdentifier)

    var menuH: [CGFloat] = []
    func setScreens(_ s: [CGRect], menu: [CGFloat]) {
        screens = s
        menuH = menu
        grounds = s.map { r in
            let p = Pile(n: Int(r.width / CELL) + 1)
            let seed = rnd(0, 100)
            for i in 0..<p.h.count {
                let x = CGFloat(i)
                p.h[i] = 16 + 9 * sin(x * 0.017 + seed) + 5 * sin(x * 0.043 + seed * 2) + 1.5 * sin(x * 0.11)
            }
            p.touch()
            return p
        }
        flakes.removeAll()
        for r in s { for _ in 0..<Int(r.width * 0.3) { spawn(in: r, anywhere: true) } }
    }

    func spawn(in r: CGRect, anywhere: Bool) {
        var y = anywhere ? rnd(r.minY, r.maxY) : r.minY - 12
        var x = rnd(r.minX - 80 - max(0, windMain) * 2.5, r.maxX + 80 + max(0, -windMain) * 2.5)
        if !anywhere && storm > 0.15 && CGFloat.random(in: 0...1) < storm * 0.55 {
            x = windMain > 0 ? r.minX - rnd(5, 60) : r.maxX + rnd(5, 60)
            y = rnd(r.minY - 20, r.maxY - 10)
        }
        if CGFloat.random(in: 0...1) < 0.018 {
            // large out-of-focus flakes close to the camera
            flakes.append(Flake(x: x, y: y, vx: 0, vy: 120, depth: 1, phase: rnd(0, 6.3),
                                r: rnd(5, 9), alpha: rnd(0.18, 0.32), term: rnd(120, 170),
                                kind: .bokeh, mass: 0))
            return
        }
        let u = CGFloat.random(in: 0...1)
        let d = u * u                             // mostly distant flakes
        let term = (22 + d * 62) * rnd(0.8, 1.2) * (1 + 0.5 * storm)
        let clump = d > 0.45 && CGFloat.random(in: 0...1) < 0.55
        var f = Flake(x: x, y: y, vx: windMain * (0.4 + d * 0.8), vy: term, depth: d, phase: rnd(0, 6.3),
                      r: (0.9 + d * 1.9) * (clump ? 1.25 : 1), alpha: 0.5 + d * 0.48, term: term,
                      kind: clump ? .clump : .flake, mass: 0)
        f.rot = rnd(0, 6.3); f.spin = rnd(-1.5, 1.5)
        f.mass = f.r * 0.5
        flakes.append(f)
    }

    func refreshWindows(now: TimeInterval) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return }
        var out: [Win] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int) != myPID,
                  ((w[kCGWindowAlpha as String] as? Double) ?? 1) > 0.05,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: b),
                  let id = w[kCGWindowNumber as String] as? Int,
                  rect.width > 120, rect.height > 60 else { continue }
            out.append(Win(id: id, rect: rect))
        }
        wins = out

        for w in wins {
            let n = Int((w.rect.width - 2 * WIN_INSET) / CELL)
            let p: Pile
            if let e = piles[w.id] { p = e } else { p = Pile(n: n); p.lastRect = w.rect; piles[w.id] = p }
            p.resize(n)
            // a window yanked hard throws its snow off
            let dx = w.rect.minX - p.lastRect.minX, dy = w.rect.minY - p.lastRect.minY
            if hypot(dx, dy) > 14 && p.maxH > 0.5 {
                shake(p, rect: w.rect, fraction: 0.65, push: CGPoint(x: -dx * 7, y: -dy * 7))
            }
            p.lastRect = w.rect
            p.lastSeen = now
            // keep drifts low under the menu bar so they don't cover menu titles
            var nearMenu = false
            for (si, sc) in screens.enumerated() where w.rect.midX >= sc.minX && w.rect.midX < sc.maxX {
                if w.rect.minY < sc.minY + menuH[si] + WIN_CAP { nearMenu = true }
            }
            p.cap = nearMenu ? 10 : WIN_CAP
        }
        piles = piles.filter { now - $0.value.lastSeen < 1800 }
    }

    func pileX0(_ r: CGRect) -> CGFloat { r.minX + WIN_INSET }

    func powder(at p: CGPoint, v: CGPoint, mass: CGFloat) {
        guard flakes.count < MAX_FLAKES + 400 else { return }
        flakes.append(Flake(x: p.x, y: p.y,
                            vx: max(-900, min(900, v.x)), vy: max(-900, min(900, v.y)),
                            depth: rnd(0.5, 1), phase: rnd(0, 6.3), r: rnd(0.5, 1.6),
                            alpha: rnd(0.55, 0.95), term: rnd(18, 40), kind: .powder,
                            life: rnd(0.9, 2.6), mass: mass))
    }

    func shake(_ p: Pile, rect: CGRect, fraction: CGFloat, push: CGPoint) {
        let x0 = pileX0(rect)
        var total: CGFloat = 0
        for i in 0..<p.h.count where p.h[i] > 0.3 {
            let amt = p.h[i] * fraction
            p.h[i] -= amt
            total += amt
            if Int.random(in: 0..<3) == 0 {
                powder(at: CGPoint(x: x0 + (CGFloat(i) + 0.5) * CELL, y: rect.minY - rnd(0, p.h[i] + amt)),
                       v: CGPoint(x: push.x * rnd(0.3, 1) + rnd(-50, 50), y: push.y * rnd(0.3, 1) - rnd(20, 160)),
                       mass: amt * 1.2)
            }
        }
        if total > 0 { p.touch() }
    }

    func occluded(_ pt: CGPoint, before k: Int) -> Bool {
        var j = 0
        while j < k && j < wins.count { if wins[j].rect.contains(pt) { return true }; j += 1 }
        return false
    }

    func step(dt: CGFloat, mouse: CGPoint) {
        t += dt
        spawnedThisFrame = 0

        updateWeather(dt: dt)
        let cap = Int(700 + CGFloat(MAX_FLAKES - 700) * snow)
        for (si, r) in screens.enumerated() {
            let rate = r.width * (0.015 + 0.2 * snow) * dt
            var k = Int(rate); if CGFloat.random(in: 0...1) < rate - CGFloat(k) { k += 1 }
            if flakes.count < cap { for _ in 0..<k { spawn(in: r, anywhere: false) } }

            // blowing snow haze
            if storm > 0.12 && CGFloat(mistCount) < storm * 26 * CGFloat(screens.count) && CGFloat.random(in: 0...1) < 4 * dt {
                let rr = rnd(140, 300)
                flakes.append(Flake(x: windMain > 0 ? r.minX - rr : r.maxX + rr, y: rnd(r.minY, r.maxY),
                                    vx: windMain * rnd(0.8, 1.2), vy: rnd(-8, 18), depth: 1, phase: rnd(0, 6.3),
                                    r: rr, alpha: rnd(0.09, 0.2), term: 0, kind: .mist, mass: 0))
            }
            // wind lifts snow off the ground drift
            if storm > 0.25 {
                let g = grounds[si]
                var drift = Int(storm * storm * 9)
                if CGFloat.random(in: 0...1) < storm { drift += 1 }
                for _ in 0..<drift {
                    let i = Int.random(in: 0..<g.h.count)
                    guard g.h[i] > 3 else { continue }
                    g.h[i] -= 0.07; g.touch()
                    let wv = windMain * rnd(0.7, 1.5)
                    flakes.append(Flake(x: r.minX + (CGFloat(i) + 0.5) * CELL, y: r.maxY - g.h[i],
                                        vx: wv, vy: -rnd(5, 70), depth: rnd(0.5, 1), phase: rnd(0, 6.3),
                                        r: rnd(0.5, 1.4), alpha: rnd(0.4, 0.85), term: rnd(15, 35),
                                        kind: .powder, life: rnd(1, 3), mass: 0.2))
                }
            }
        }
        if storm > 0.35 {
            for w in wins.prefix(8) {
                guard let p = piles[w.id], CGFloat.random(in: 0...1) < storm * 0.9 else { continue }
                let i = Int.random(in: 0..<p.h.count)
                guard p.h[i] > 2 else { continue }
                p.h[i] -= 0.12; p.touch()
                powder(at: CGPoint(x: pileX0(w.rect) + (CGFloat(i) + 0.5) * CELL, y: w.rect.minY - p.h[i]),
                       v: CGPoint(x: windMain * rnd(0.7, 1.4), y: -rnd(5, 60)), mass: 0.15)
            }
        }

        // wind: slow gusts plus spatial waves
        let gustK = 1 + 3.5 * storm
        let gust = (9 * sin(t * 0.09) + 6 * sin(t * 0.31 + 1.7) + 3 * sin(t * 0.83 + 0.4) + storm * 25 * sin(t * 1.7)) * gustK
        let base = windMain
        mistCount = 0

        var keep: [Flake] = []
        keep.reserveCapacity(flakes.count)
        outer: for var f in flakes {
            let y0 = f.y
            let local = (7 + 30 * storm) * sin(f.y * 0.0042 + f.x * 0.0017 + t * 0.55)
            let flutter = sin(t * (1.1 + f.depth * 1.6) + f.phase) * (6 + 13 * f.depth)
            let targetVx = (base + gust) * (0.4 + f.depth * 0.8) + local * (0.4 + f.depth) + flutter

            switch f.kind {
            case .mist:
                f.vx += (base * 1.05 + gust * 0.5 - f.vx) * min(1, 0.6 * dt)
                f.vy += (8 * sin(t * 0.4 + f.phase) - f.vy) * min(1, 0.5 * dt)
                mistCount += 1
            case .powder:
                // powder: heavy drag, fades out
                f.vx += (targetVx * 0.6 - f.vx) * min(1, 3.5 * dt)
                f.vy += (f.term - f.vy) * min(1, 2.6 * dt)
                f.vx += rnd(-25, 25) * dt * 8
                f.life -= dt
                if f.life <= 0 { continue outer }
            default:
                if f.vy < f.term { f.vy += 500 * dt; f.vx += (targetVx - f.vx) * 0.8 * dt }
                else { f.vy += (f.term - f.vy) * 1.5 * dt; f.vx += (targetVx - f.vx) * 1.8 * dt }
                f.rot += f.spin * dt
            }
            f.x += f.vx * dt
            f.y += f.vy * dt

            if f.vy > 0 && f.kind != .bokeh && f.kind != .mist {
                for k in 0..<wins.count {
                    let w = wins[k]
                    guard let p = piles[w.id] else { continue }
                    let x0 = pileX0(w.rect)
                    let col = Int(floor((f.x - x0) / CELL))
                    guard col >= 0, col < p.h.count else { continue }
                    let surf = w.rect.minY - p.h[col]
                    if y0 <= surf && f.y >= surf {
                        if !occluded(CGPoint(x: f.x, y: surf), before: k) {
                            p.add(at: col, f.mass)
                            continue outer
                        }
                    }
                }
                for si in 0..<screens.count {
                    let s = screens[si]
                    guard f.x >= s.minX && f.x < s.maxX else { continue }
                    let g = grounds[si]
                    let col = min(g.h.count - 1, max(0, Int((f.x - s.minX) / CELL)))
                    if f.y >= s.maxY - g.h[col] {
                        g.add(at: col, f.mass * 0.8)
                        continue outer
                    }
                }
            }
            var alive = false
            let mx: CGFloat = f.kind == .mist ? f.r + 700 : 700
            for s in screens where f.x > s.minX - mx && f.x < s.maxX + mx && f.y < s.maxY + (f.kind == .mist ? f.r : 30) && f.y > s.minY - 900 {
                alive = true; break
            }
            if alive { keep.append(f) }
        }
        flakes = keep

        sweep(mouse: mouse, dt: dt)

        meltClock += dt
        let doMelt = meltClock > 3
        if doMelt { meltClock = 0 }
        for p in piles.values {
            if doMelt { p.melt(0.012) }
            p.relax(cap: p.cap, roundEdges: true)
        }
        for g in grounds {
            if doMelt { g.melt(0.006) }
            g.relax(cap: GROUND_CAP, roundEdges: false)
        }
    }

    // sweeping with the cursor
    func sweep(mouse m: CGPoint, dt: CGFloat) {
        defer { prevMouse = m }
        guard let pm = prevMouse else { return }
        let v = CGPoint(x: m.x - pm.x, y: m.y - pm.y)
        let dist = hypot(v.x, v.y)
        guard dist > 1, dt > 0 else { return }
        let speed = dist / dt
        let vel = CGPoint(x: v.x / dt, y: v.y / dt)
        let radius = max(8, min(30, 7 + speed * 0.012))

        func brush(_ p: Pile, x0: CGFloat, base: CGFloat) {
            let col = Int(floor((m.x - x0) / CELL))
            let rc = Int(radius / CELL)
            var removed: [(Int, CGFloat)] = []
            var total: CGFloat = 0
            for c in (col - rc)...(col + rc) where c >= 0 && c < p.h.count && p.h[c] > 0.1 {
                let k = max(0, 1 - CGFloat(abs(c - col)) / CGFloat(rc + 1))
                let amt = p.h[c] * min(1, k * 1.2) * 0.9
                p.h[c] -= amt
                total += amt
                removed.append((c, amt))
            }
            guard total > 0.05 else { return }
            p.touch()
            // some snow gets pushed ahead, the rest is thrown up as powder
            let pushCol = col + (v.x > 0 ? rc + 1 : -rc - 1)
            if pushCol >= 0 && pushCol < p.h.count && abs(v.x) > abs(v.y) { p.add(at: pushCol, total * 0.25) }
            let budget = max(0, 45 - spawnedThisFrame)
            let cnt = min(budget, Int(total / 0.9) + 1)
            guard cnt > 0 else { return }
            for j in 0..<cnt {
                let (c, amt) = removed[j % removed.count]
                powder(at: CGPoint(x: x0 + (CGFloat(c) + rnd(0, 1)) * CELL, y: base - rnd(0, max(amt, 1))),
                       v: CGPoint(x: vel.x * rnd(0.25, 0.7) + rnd(-40, 40),
                                  y: vel.y * rnd(0.25, 0.7) - rnd(30, 170)),
                       mass: total * 0.5 / CGFloat(cnt))
            }
            spawnedThisFrame += cnt
        }

        for k in 0..<wins.count {
            let w = wins[k]
            if occluded(m, before: k) { break }
            if let p = piles[w.id] {
                let x0 = pileX0(w.rect)
                let col = Int(floor((m.x - x0) / CELL))
                if col >= -8 && col < p.h.count + 8 {
                    let hc = p.h[min(max(col, 0), p.h.count - 1)]
                    if m.y >= w.rect.minY - hc - 8 && m.y <= w.rect.minY + 14 { brush(p, x0: x0, base: w.rect.minY); return }
                }
            }
            if w.rect.contains(m) { return }
        }
        for si in 0..<screens.count where screens[si].contains(m) {
            let s = screens[si], g = grounds[si]
            let col = min(g.h.count - 1, max(0, Int((m.x - s.minX) / CELL)))
            if m.y >= s.maxY - g.h[col] - 8 { brush(g, x0: s.minX, base: s.maxY) }
        }
    }

    func shakeAll() {
        for w in wins { if let p = piles[w.id] { shake(p, rect: w.rect, fraction: 1, push: .zero) } }
        for g in grounds { for i in 0..<g.h.count { g.h[i] *= 0.35 }; g.touch() }
    }
}

// MARK: - Textures

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func bitmap(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func softDisc(px: Int, stops: [CGFloat], locs: [CGFloat]) -> SKTexture {
    let c = bitmap(px, px)
    let cols = stops.map { CGColor(gray: 1, alpha: $0) } as CFArray
    let g = CGGradient(colorsSpace: sRGB, colors: cols, locations: locs)!
    let m = CGPoint(x: CGFloat(px) / 2, y: CGFloat(px) / 2)
    c.drawRadialGradient(g, startCenter: m, startRadius: 0, endCenter: m, endRadius: CGFloat(px) / 2, options: [])
    return SKTexture(cgImage: c.makeImage()!)
}

func clumpTexture() -> SKTexture {
    let px = 64
    let c = bitmap(px, px)
    let cols = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0.7), CGColor(gray: 1, alpha: 0)] as CFArray
    let g = CGGradient(colorsSpace: sRGB, colors: cols, locations: [0, 0.45, 1])!
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<Int.random(in: 4...6, using: &rng) {
        let r = CGFloat.random(in: 9...15, using: &rng)
        let m = CGPoint(x: 32 + .random(in: -9...9, using: &rng), y: 32 + .random(in: -9...9, using: &rng))
        c.drawRadialGradient(g, startCenter: m, startRadius: 0, endCenter: m, endRadius: r, options: [])
    }
    return SKTexture(cgImage: c.makeImage()!)
}

func glintTexture() -> SKTexture {
    let px = 32
    let c = bitmap(px, px)
    let m = CGFloat(px) / 2
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    let p = CGMutablePath()
    p.move(to: CGPoint(x: m, y: 0)); p.addQuadCurve(to: CGPoint(x: px, y: px / 2), control: CGPoint(x: m, y: m))
    p.addQuadCurve(to: CGPoint(x: m, y: CGFloat(px)), control: CGPoint(x: m, y: m))
    p.addQuadCurve(to: CGPoint(x: 0, y: m), control: CGPoint(x: m, y: m))
    p.addQuadCurve(to: CGPoint(x: m, y: 0), control: CGPoint(x: m, y: m))
    c.addPath(p); c.fillPath()
    let g = CGGradient(colorsSpace: sRGB, colors: [CGColor(gray: 1, alpha: 0.9), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(g, startCenter: CGPoint(x: m, y: m), startRadius: 0, endCenter: CGPoint(x: m, y: m), endRadius: 6, options: [])
    return SKTexture(cgImage: c.makeImage()!)
}

// A drift is drawn as overlapping round-topped lumps, wider than a column,
// so the outline stays smooth.
let LUMP_W: CGFloat = 20
let LUMP_CAP: CGFloat = 4
func lumpTexture() -> SKTexture {
    let sc: CGFloat = 4
    let w = Int(LUMP_W * sc), h = Int(24 * sc)
    let c = bitmap(w, h)
    c.scaleBy(x: sc, y: sc)
    let H: CGFloat = 24
    let shape = CGMutablePath()
    shape.move(to: .zero)
    shape.addLine(to: CGPoint(x: 0, y: H - LUMP_CAP))
    shape.addCurve(to: CGPoint(x: LUMP_W / 2, y: H), control1: CGPoint(x: 0, y: H - 1), control2: CGPoint(x: LUMP_W * 0.2, y: H))
    shape.addCurve(to: CGPoint(x: LUMP_W, y: H - LUMP_CAP), control1: CGPoint(x: LUMP_W * 0.8, y: H), control2: CGPoint(x: LUMP_W, y: H - 1))
    shape.addLine(to: CGPoint(x: LUMP_W, y: 0))
    shape.closeSubpath()
    c.addPath(shape); c.clip()
    let g = CGGradient(colorsSpace: sRGB, colors: [
        CGColor(srgbRed: 0.86, green: 0.91, blue: 0.98, alpha: 1),
        CGColor(srgbRed: 0.96, green: 0.975, blue: 1.0, alpha: 1),
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)] as CFArray, locations: [0, 0.4, 1])!
    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
    let t = SKTexture(cgImage: c.makeImage()!)
    t.filteringMode = .linear
    return t
}

func shadowTexture() -> SKTexture {
    let c = bitmap(4, 32)
    let g = CGGradient(colorsSpace: sRGB, colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0.42)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 32), options: [])
    return SKTexture(cgImage: c.makeImage()!)
}

// MARK: - Scene (one per display)

final class PileNode: SKNode {
    var cols: [SKSpriteNode] = []
    var shadow: SKSpriteNode?
    var ver = -1
    var empty = true

    func update(_ p: Pile, colTex: SKTexture) {
        guard ver != p.version else { return }
        ver = p.version
        let n = p.h.count
        while cols.count < n {
            let s = SKSpriteNode(texture: colTex)
            s.anchorPoint = CGPoint(x: 0.5, y: 0)
            s.centerRect = CGRect(x: 0, y: 0.25, width: 1, height: 0.45)   // don't stretch the rounded top
            s.position = CGPoint(x: PAD + (CGFloat(cols.count) + 0.5) * CELL, y: 0)
            addChild(s); cols.append(s)
        }
        while cols.count > n { cols.removeLast().removeFromParent() }
        var sum: CGFloat = 0
        for i in 0..<n {
            let h = p.h[i]
            sum += h
            let c = cols[i]
            if h < 0.15 { if !c.isHidden { c.isHidden = true } }
            else {
                if c.isHidden { c.isHidden = false }
                c.size = CGSize(width: LUMP_W, height: max(LUMP_CAP + 1, h + LUMP_CAP * 0.55))
            }
        }
        empty = sum < 0.5
        if let sh = shadow {
            sh.size = CGSize(width: max(0, CGFloat(n) * CELL - 4), height: 6)
            sh.alpha = min(1, sum / CGFloat(max(n, 1)) / 4)
        }
    }
}

final class WinNodes {
    let eraser: SKSpriteNode
    let pile: PileNode
    init(eraser: SKSpriteNode, pile: PileNode) { self.eraser = eraser; self.pile = pile }
}

final class SnowScene: SKScene {
    let sim: Sim
    let origin: CGPoint
    var onTick: ((TimeInterval) -> Void)?
    var flakeNodes: [SKSpriteNode] = []
    var winNodes: [Int: WinNodes] = [:]
    let ground = PileNode()
    let texDisc = softDisc(px: 32, stops: [1, 0.85, 0.25, 0], locs: [0, 0.3, 0.65, 1])
    let texPowder = softDisc(px: 16, stops: [1, 0.6, 0], locs: [0, 0.4, 1])
    let texBokeh = softDisc(px: 64, stops: [0.55, 0.45, 0.2, 0], locs: [0, 0.5, 0.8, 1])
    let texClumps = (0..<4).map { _ in clumpTexture() }
    let texGlint = glintTexture()
    let texCol = lumpTexture()
    let texShadow = shadowTexture()

    let roofs: Bool     // layer above the menu bar, draws only window drifts
    init(size: CGSize, sim: Sim, origin: CGPoint, roofs: Bool) {
        self.sim = sim; self.origin = origin; self.roofs = roofs
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .resizeFill
        ground.zPosition = 2
        ground.position = CGPoint(x: -PAD, y: -1)
        ground.isHidden = roofs
        addChild(ground)
    }
    required init?(coder: NSCoder) { fatalError() }

    func sp(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x - origin.x, y: size.height - (y - origin.y)) }

    override func update(_ currentTime: TimeInterval) {
        onTick?(currentTime)
        sync()
    }

    func glint(on node: PileNode, _ p: Pile, chance: CGFloat) {
        guard !node.empty, CGFloat.random(in: 0...1) < chance else { return }
        let i = Int.random(in: 0..<p.h.count)
        guard p.h[i] > 2 else { return }
        let s = SKSpriteNode(texture: texGlint)
        let sz = rnd(3, 7)
        s.size = CGSize(width: sz, height: sz)
        s.position = CGPoint(x: PAD + (CGFloat(i) + 0.5) * CELL, y: p.h[i] - rnd(0.5, min(4, p.h[i])))
        s.zPosition = 0.5
        s.alpha = 0
        s.zRotation = rnd(0, 0.8)
        s.run(.sequence([.fadeAlpha(to: rnd(0.5, 0.95), duration: 0.18), .fadeOut(withDuration: rnd(0.3, 0.7)), .removeFromParent()]))
        node.addChild(s)
    }

    func sync() {
        let rect = CGRect(origin: origin, size: size).insetBy(dx: -12, dy: -12)
        let mistRect = CGRect(origin: origin, size: size).insetBy(dx: -320, dy: -320)

        if !roofs {
        var used = 0
        for f in sim.flakes where (f.kind == .mist ? mistRect : rect).contains(CGPoint(x: f.x, y: f.y)) {
            let node: SKSpriteNode
            if used < flakeNodes.count { node = flakeNodes[used] }
            else { node = SKSpriteNode(texture: texDisc); node.zPosition = 1; addChild(node); flakeNodes.append(node) }
            used += 1
            let tex: SKTexture
            var sz = f.r * 3
            switch f.kind {
            case .flake: tex = texDisc
            case .clump: tex = texClumps[Int(f.phase * 10) % texClumps.count]; sz = f.r * 3.4
            case .bokeh: tex = texBokeh
            case .powder: tex = texPowder; sz = f.r * 2.6
            case .mist: tex = texBokeh; sz = f.r * 2
            }
            if node.texture !== tex { node.texture = tex }
            if node.isHidden { node.isHidden = false }
            node.position = sp(f.x, f.y)
            let speed = hypot(f.vx, f.vy)
            if f.kind != .mist && f.kind != .bokeh && speed > 90 {
                // motion blur in strong wind
                node.size = CGSize(width: sz * min(4.5, speed / 80), height: sz * 0.85)
                node.zRotation = atan2(-f.vy, f.vx)
            } else {
                node.size = CGSize(width: sz, height: sz * (f.kind == .mist ? 0.55 : 1))
                node.zRotation = f.kind == .mist ? 0 : f.rot
            }
            switch f.kind {
            case .powder: node.alpha = f.alpha * min(1, f.life / 0.7)
            case .mist: node.alpha = f.alpha * sim.storm
            default: node.alpha = min(1, f.alpha * (1 + 0.3 * sim.storm))
            }
        }
        if used < flakeNodes.count { for i in used..<flakeNodes.count where !flakeNodes[i].isHidden { flakeNodes[i].isHidden = true } }

        for (si, s) in sim.screens.enumerated() where abs(s.minX - origin.x) < 1 && abs(s.minY - origin.y) < 1 {
            let g = sim.grounds[si]
            ground.update(g, colTex: texCol)
            glint(on: ground, g, chance: 0.35)
        }

        }

        // back to front: clear the area under each window, then draw its drift
        var seen = Set<Int>()
        let n = sim.wins.count
        for (k, w) in sim.wins.enumerated() {
            guard w.rect.insetBy(dx: -10, dy: -WIN_CAP - 10).intersects(rect), let p = sim.piles[w.id] else { continue }
            seen.insert(w.id)
            let wn: WinNodes
            if let e = winNodes[w.id] { wn = e } else {
                let er = SKSpriteNode(color: NSColor(white: 0, alpha: 0), size: .zero)
                er.blendMode = .replace
                let pl = PileNode()
                let sh = SKSpriteNode(texture: texShadow)
                sh.anchorPoint = CGPoint(x: 0, y: 1)
                sh.position = CGPoint(x: PAD + 2, y: 0.5)
                sh.zPosition = -0.2
                pl.addChild(sh); pl.shadow = sh
                addChild(er); addChild(pl)
                wn = WinNodes(eraser: er, pile: pl)
                winNodes[w.id] = wn
            }
            let z = CGFloat(10 + (n - k) * 3)
            wn.eraser.zPosition = z
            wn.pile.zPosition = z + 1
            if wn.eraser.size != w.rect.size { wn.eraser.size = w.rect.size }
            wn.eraser.position = sp(w.rect.midX, w.rect.midY)
            if roofs { wn.pile.update(p, colTex: texCol) } else if !wn.pile.isHidden { wn.pile.isHidden = true }
            wn.pile.position = sp(sim.pileX0(w.rect) - PAD, w.rect.minY + 1)
            if roofs { glint(on: wn.pile, p, chance: min(0.25, CGFloat(p.h.count) / 2000)) }
        }
        for (id, wn) in winNodes where !seen.contains(id) {
            wn.eraser.removeFromParent(); wn.pile.removeFromParent(); winNodes[id] = nil
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    var scenes: [SnowScene] = []
    var statusItem: NSStatusItem!
    let sim = Sim()
    var lastTick: TimeInterval = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        buildWindows()
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "❄"
        let menu = NSMenu()
        let shake = NSMenuItem(title: "Shake off snow", action: #selector(shakeAll), keyEquivalent: "")
        shake.target = self
        menu.addItem(shake)
        let weather = NSMenuItem(title: "Weather", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let names = ["Auto", "Light snow", "Snowfall", "Blizzard"]
        for (i, name) in names.enumerated() {
            let it = NSMenuItem(title: name, action: #selector(setMode(_:)), keyEquivalent: "")
            it.target = self; it.tag = i
            it.state = sim.mode == i ? .on : .off
            sub.addItem(it)
        }
        weather.submenu = sub
        menu.addItem(weather)
        weatherMenu = sub
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc func shakeAll() { sim.shakeAll() }
    var weatherMenu: NSMenu?
    @objc func setMode(_ item: NSMenuItem) {
        sim.mode = item.tag
        UserDefaults.standard.set(item.tag, forKey: "weatherMode")
        weatherMenu?.items.forEach { $0.state = $0.tag == item.tag ? .on : .off }
    }

    var primaryH: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    func cgRect(_ f: NSRect) -> CGRect { CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height) }

    @objc func rebuild() {
        windows.forEach { $0.close() }
        windows.removeAll(); scenes.removeAll()
        buildWindows()
    }

    func buildWindows() {
        sim.setScreens(NSScreen.screens.map { cgRect($0.frame) },
                       menu: NSScreen.screens.map { $0.frame.maxY - $0.visibleFrame.maxY })
        for (i, screen) in NSScreen.screens.enumerated() { for roofs in [false, true] {
            let f = screen.frame
            let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            // base layer sits above app windows but below the Dock; roofs go above the menu bar
            w.level = roofs ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2) : NSWindow.Level(rawValue: 2)
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            w.setFrame(f, display: false)

            let v = SKView(frame: NSRect(origin: .zero, size: f.size))
            v.allowsTransparency = true
            v.ignoresSiblingOrder = true
            v.preferredFramesPerSecond = 60
            let scene = SnowScene(size: f.size, sim: sim, origin: cgRect(f).origin, roofs: roofs)
            if i == 0 && !roofs { scene.onTick = { [weak self] now in self?.tick(now) } }
            v.presentScene(scene)
            w.contentView = v
            w.orderFrontRegardless()
            windows.append(w)
            scenes.append(scene)
        } }
    }

    func tick(_ now: TimeInterval) {
        let dt = lastTick == 0 ? 1.0 / 60 : min(0.05, now - lastTick)
        lastTick = now
        sim.refreshWindows(now: now)
        let ml = NSEvent.mouseLocation
        sim.step(dt: CGFloat(dt), mouse: CGPoint(x: ml.x, y: primaryH - ml.y))
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
