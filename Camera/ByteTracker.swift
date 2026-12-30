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
    static func values(_ r: CGRect) -> [CGFloat] { [r.midX,r.midY,r.width/r.height,r.height] }
    init(_ b: Box, _ number: Int, _ time: Double) {
        id = number
        cls = b.cls
        last = time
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
        let noise = pow(max(1,b.rect.height/20),2)
        for (i,value) in Self.values(b.rect).enumerated() {
            axes[i].correct(value,noise:i == 2 ? 0.1 : noise)
        }
        missed = 0
        last = time
    }
}

final class ByteTracker {
    private var tracks = [Track]()
    private var nextID = 1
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

    func step(_ detections: [Box], high: Float, time: Double) -> [Box] {
        let elapsed = time-(previous ?? time)
        if elapsed < 0 || elapsed > 1 { tracks.removeAll() }
        previous = time
        tracks.removeAll { time-$0.last > 1 || $0.missed > 30 }
        let dt = CGFloat(max(0,min(30,elapsed*30)))
        for i in tracks.indices {
            for k in 0..<4 { tracks[i].axes[k].predict(dt) }
        }
        let input = detections.filter { !$0.rect.isEmpty && $0.score >= min(0.1,high/2) }
            .sorted { $0.score > $1.score }.prefix(100)
        let strong = input.filter { $0.score >= high }
        let weak = input.filter { $0.score < high }
        var matched = Set<Int>(), claimed = Set<Int>(), output = [Box]()
        // First recover lost and active tracks, then rescue active tracks with weak boxes.
        for pass in 0...1 {
            let indices = tracks.indices.filter { !matched.contains($0) && (pass == 0 || tracks[$0].missed == 0) }
            let boxes = pass == 0 ? strong : weak
            let costs: [[Double]] = indices.map { i in
                let a = tracks[i].rect
                return boxes.map { b in
                    guard tracks[i].cls == b.cls else { return 2.0 }
                    let r = a.intersection(b.rect)
                    if r.isEmpty { return 1.0 }
                    let area = r.width*r.height
                    let union = a.width*a.height + b.rect.width*b.rect.height - area
                    return 1.0-Double(area/union)
                }
            }
            for (row,j) in assign(costs,limit:pass == 0 ? 0.8 : 0.5) {
                let i = indices[row]
                matched.insert(i)
                if pass == 0 { claimed.insert(j) }
                var b = boxes[j]
                tracks[i].update(b,time:time)
                b.trackID = tracks[i].id
                output.append(b)
            }
        }
        for i in tracks.indices where !matched.contains(i) { tracks[i].missed += 1 }
        for j in strong.indices where !claimed.contains(j) {
            var b = strong[j]
            b.trackID = nextID
            tracks.append(Track(b,nextID,time))
            nextID += 1
            output.append(b)
        }
        if tracks.count > 120 { tracks = Array(tracks.sorted { $0.last > $1.last }.prefix(120)) }
        return output
    }
}
