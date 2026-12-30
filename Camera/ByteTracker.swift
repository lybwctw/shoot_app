import Foundation
import CoreGraphics

struct Box {
    let rect: CGRect
    let cls: Int
    let score: Float
    var trackID: Int? = nil
}

// Independent constant-velocity Kalman filters for center, aspect ratio and height.
private struct Axis {
    var x: CGFloat
    var v: CGFloat = 0
    var p: CGFloat = 4, cross: CGFloat = 0, q: CGFloat = 16
    mutating func predict(_ dt: CGFloat) {
        x += dt*v
        p += 2*dt*cross + dt*dt*q + dt
        cross += dt*q
        q += 0.25*dt
    }
    mutating func correct(_ measurement: CGFloat, noise: CGFloat) {
        let innovation = measurement-x
        let k = p/(p+noise), gain = cross/(p+noise)
        x += k*innovation
        v += gain*innovation
        q -= gain*cross
        cross *= 1-k
        p *= 1-k
    }
}

private struct Track {
    let id: Int, cls: Int
    var axes: [Axis]
    var missed = 0
    var last: Double
    var observed: CGRect
    var velocity = CGVector.zero
    var samples = 1
    static func values(_ r: CGRect) -> [CGFloat] { [r.midX,r.midY,r.width/r.height,r.height] }
    init(_ b: Box, _ number: Int, _ time: Double) {
        id = number
        cls = b.cls
        last = time
        observed = b.rect
        axes = Self.values(b.rect).map { Axis(x:$0) }
        let variance = pow(max(1,b.rect.height/20),2)
        for i in [0,1,3] {
            axes[i].p = 4*variance
            axes[i].q = 16*variance
        }
    }
    var rect: CGRect {
        let h = max(1,axes[3].x), w = max(1,h*axes[2].x)
        return CGRect(x:axes[0].x-w/2,y:axes[1].x-h/2,width:w,height:h)
    }
    mutating func update(_ b: Box, time: Double) {
        let dt = CGFloat(time-last)
        if cls == 2 && dt > 0.35 {
            // Don't carry stale velocity through an occlusion.
            self = Track(b,id,time)
            return
        }
        if dt > 0.001 {
            let rebound = cls == 0 && velocity.dy > observed.height*3 &&
                b.rect.midY < observed.midY - observed.height*0.15
            let weight: CGFloat = samples == 1 || rebound ? 1 : 0.7
            velocity.dx += weight*((b.rect.midX-observed.midX)/dt-velocity.dx)
            velocity.dy += weight*((b.rect.midY-observed.midY)/dt-velocity.dy)
            if rebound {
                // Discard the downward momentum immediately on a direction reversal.
                axes[1] = Axis(x:b.rect.midY,v:velocity.dy/30)
            }
            samples += 1
        }
        observed = b.rect
        let noise = pow(max(1,b.rect.height/20),2)
        for (i,value) in Self.values(b.rect).enumerated() {
            axes[i].correct(value,noise:i == 2 ? 0.1 : noise)
        }
        missed = 0
        last = time
    }

    // Compare with both the last observation and a short extrapolation.
    // Foot position remains informative when a player crouches or raises arms.
    func playerCost(_ b: Box, time: Double, weak: Bool) -> Double {
        let age = max(0,time-last)
        let h = max(observed.height,b.rect.height)
        let ratio = min(observed.height,b.rect.height)/h
        guard ratio >= 0.45 else { return 2 }
        let dt = CGFloat(min(age,0.35))
        let dx = b.rect.midX-observed.midX
        let dy = b.rect.midY-observed.midY
        let feet = b.rect.maxY-observed.maxY
        let still = hypot(dx,min(abs(dy),abs(feet)))/h
        let moving = hypot(dx-velocity.dx*dt,dy-velocity.dy*dt)/h
        let distance = min(still,moving)
        let gate = min(0.85,0.32+CGFloat(age)*0.7)
        guard distance <= gate else { return 2 }
        let penalty = 0.18*Double(1-ratio) + 0.09*age
        return Double(distance/gate)*(weak ? 0.43 : 0.62) + penalty
    }

    // Small fast balls often move several diameters between processed frames.
    // Compare both the Kalman prediction and recent measured velocity.
    func ballCost(_ b: Box, time: Double, weak: Bool) -> Double {
        let gap = CGFloat(max(0,time-last))
        let size = max(1,(observed.width+observed.height)/2)
        let ratio = (b.rect.width+b.rect.height)/(2*size)
        guard ratio >= 0.45, ratio <= 2.2 else { return 2 }
        let x = observed.midX + velocity.dx*gap
        let y = observed.midY + velocity.dy*gap
        let predicted = rect
        let d1 = hypot(x-b.rect.midX,y-b.rect.midY)
        let d2 = hypot(predicted.midX-b.rect.midX,predicted.midY-b.rect.midY)
        var distance = min(d1,d2)/size
        // Allow an impact anywhere in a short frame gap. Horizontal motion
        // should stay consistent even as the vertical velocity reverses.
        if samples >= 2 && gap <= 0.22 && velocity.dy > size*3 && abs(ratio-1) < 0.4 {
            let lateral = abs(x-b.rect.midX)/size
            let rise = (observed.midY-b.rect.midY)/size
            let travelY = velocity.dy*gap/size
            if lateral < 1.1 && rise >= -travelY && rise <= travelY+0.85 {
                let reflected = abs(rise-0.75*travelY)
                distance = min(distance,0.35+lateral+0.25*reflected)
            }
        }
        // A rim impact can reverse velocity while the ball is hidden.
        if !weak && samples >= 3 && missed >= 2 && gap <= 0.85 && abs(ratio-1) < 0.35 {
            let near = hypot(observed.midX-b.rect.midX,observed.midY-b.rect.midY)/size
            if near < 2.5 { distance = min(distance,near+1) }
        }
        let speed = hypot(velocity.dx,velocity.dy)/size
        let travel = min(6,speed*gap)
        let radius = min(8,1.4 + 38*gap + 0.5*travel)
        let gate = (samples == 1 ? min(8,2 + 60*gap) : radius) * (weak ? 0.8 : 1)
        guard distance <= gate, gap <= (weak ? 0.25 : 0.85) else { return 2 }
        let sizeError = abs(log(Double(ratio)))
        let penalty = 0.16*sizeError + min(0.24,Double(missed)*0.04)
        return 0.025 + Double(distance/gate)*(weak ? 0.42 : 0.67) + penalty
    }
}

final class ByteTracker {
    private var tracks = [Track]()
    private let fixedIDs: [Int:Int]
    private var nextID: Int

    init(singleCourt: Bool = true) {
        fixedIDs = singleCourt ? [0:1, 1:2] : [:]
        nextID = singleCourt ? 3 : 1
    }
    private var previous: Double?

    // Hungarian assignment with one unmatched option per track.
    private func assign(_ costs: [[Double]], limit: Double) -> [(Int,Int)] {
        let n = costs.count, real = costs.first?.count ?? 0
        guard n > 0, real > 0 else { return [] }
        let m = real+n
        var u = [Double](repeating:0,count:n+1), v = [Double](repeating:0,count:m+1)
        var owner = [Int](repeating:0,count:m+1), way = owner
        for i in 1...n {
            owner[0] = i
            var j = 0
            var used = [Bool](repeating:false,count:m+1)
            var best = [Double](repeating:.infinity,count:m+1)
            repeat {
                used[j] = true
                let row = owner[j]
                var delta = Double.infinity, next = 0
                for k in 1...m where !used[k] {
                    let cost = k > real ? limit : costs[row-1][k-1]
                    let d = cost-u[row]-v[k]
                    if d < best[k] { best[k] = d; way[k] = j }
                    if best[k] < delta { delta = best[k]; next = k }
                }
                for k in 0...m {
                    if used[k] { u[owner[k]] += delta; v[k] -= delta }
                    else { best[k] -= delta }
                }
                j = next
            } while owner[j] != 0
            repeat {
                let k = way[j]
                owner[j] = owner[k]
                j = k
            } while j != 0
        }
        return (1...real).compactMap { j in
            let i = owner[j]-1
            guard i >= 0, costs[i][j-1] <= limit else { return nil }
            return (i,j-1)
        }
    }

    // Nearly identical person boxes can otherwise start a second track that
    // competes with the first on every subsequent frame.
    private func distinctBoxes(_ sorted: [Box]) -> [Box] {
        var kept = [Box]()
        for b in sorted {
            if b.cls == 2 && kept.contains(where: { other in
                guard other.cls == 2 else { return false }
                let a = other.rect, r = b.rect
                let overlap = a.intersection(r)
                guard !overlap.isEmpty else { return false }
                let area = overlap.width * overlap.height
                let union = a.width*a.height + r.width*r.height - area
                return area > 0.8*union && abs(a.midX-r.midX) < min(a.width,r.width)*0.12
            }) { continue }
            kept.append(b)
        }
        return kept
    }

    func step(_ detections: [Box], high: Float, time: Double) -> [Box] {
        let elapsed = time-(previous ?? time)
        if elapsed < 0 { tracks.removeAll() }
        previous = time
        tracks.removeAll {
            if $0.cls == 2 { return time-$0.last > 2.5 }
            return time-$0.last > 1 || $0.missed > 30
        }
        let dt = CGFloat(max(0,min(30,elapsed*30)))
        for i in tracks.indices {
            for k in 0..<4 { tracks[i].axes[k].predict(dt) }
        }
        let ranked = detections.filter { !$0.rect.isEmpty && $0.score >= min(0.1,high/2) }
            .sorted { $0.score > $1.score }.prefix(100)
        let input = distinctBoxes(Array(ranked))
        let strong = input.filter { $0.score >= high }
        let weak = input.filter { $0.score < high }
        var matched = Set<Int>(), claimed = Set<Int>(), output = [Box]()
        // Match visible players before dormant tracks. Reserve each detection
        // only once, including during weak-score recovery.
        var usedWeak = Set<Int>()
        for stage in 0..<4 {
            let pass = stage / 2
            let recovering = stage % 2 == 1
            let indices = tracks.indices.filter { index in
                guard !matched.contains(index) else { return false }
                let track = tracks[index]
                let dormant = track.cls == 2 && track.missed > 0
                guard dormant == recovering else { return false }
                if pass == 0 { return true }
                if track.cls == 2 { return time-track.last <= 1.2 }
                return track.missed == 0 || (track.cls == 0 && track.missed <= 4)
            }
            guard !indices.isEmpty else { continue }
            let candidates = pass == 0 ? strong : weak
            let available = candidates.indices.filter { pass == 0 ? !claimed.contains($0) : !usedWeak.contains($0) }
            guard !available.isEmpty else { continue }
            let boxes = available.map { candidates[$0] }
            let costs: [[Double]] = indices.map { i in
                let a = tracks[i].rect
                return boxes.map { b in
                    guard tracks[i].cls == b.cls else { return 2.0 }
                    let r = a.intersection(b.rect)
                    let area: CGFloat = r.isEmpty ? 0 : r.width*r.height
                    let union = a.width*a.height + b.rect.width*b.rect.height - area
                    let cost = 1.0-Double(area/union)
                    if b.cls == 2 {
                        let position = tracks[i].playerCost(b,time:time,weak:pass == 1)
                        let age = time-tracks[i].last
                        if age > 0.35 { return position }
                        let distanceCost = min(cost,position + 0.10*cost)
                        // Break ties between dormant IDs in favor of the most recent one.
                        return distanceCost + min(0.18,Double(tracks[i].missed)*0.025)
                    }
                    let motion = b.cls == 0 ? min(cost,tracks[i].ballCost(b,time:time,weak:pass == 1)) : cost
                    // For a singleton prefer a plausible match with stronger evidence.
                    if fixedIDs[b.cls] != nil && motion <= (pass == 0 ? 0.8 : 0.5) {
                        return motion * (1 - 0.25*Double(b.score))
                    }
                    return motion
                }
            }
            for (row,j) in assign(costs,limit:pass == 0 ? 0.8 : 0.5) {
                let i = indices[row]
                matched.insert(i)
                if pass == 0 { claimed.insert(available[j]) }
                else { usedWeak.insert(available[j]) }
                var b = boxes[j]
                tracks[i].update(b,time:time)
                b.trackID = tracks[i].id
                output.append(b)
            }
        }
        for i in tracks.indices where !matched.contains(i) { tracks[i].missed += 1 }
        var emitted = Set(output.map { $0.cls })
        for j in strong.indices where !claimed.contains(j) {
            var b = strong[j]
            if let id = fixedIDs[b.cls] {
                // One physical object per reserved class. Reacquire with fresh
                // motion state but keep its identity, even after a long gap.
                guard emitted.insert(b.cls).inserted else { continue }
                tracks.removeAll { $0.cls == b.cls }
                tracks.append(Track(b,id,time))
                b.trackID = id
                output.append(b)
                continue
            }
            b.trackID = nextID
            tracks.append(Track(b,nextID,time))
            nextID += 1
            output.append(b)
        }
        if tracks.count > 120 { tracks = Array(tracks.sorted { $0.last > $1.last }.prefix(120)) }
        return output
    }
}
