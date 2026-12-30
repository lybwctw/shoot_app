import Foundation
import CoreGraphics

struct ShotCounter {
    private(set) var trail = ShotTrail()
    private var rim: CGRect?
    private var seen = -Double.infinity
    private var last: (CGPoint,Double)?
    private var armed: Double?
    private var through: Bool?
    private var events: [(time:Double, made:Bool)] = []
    var made: Int { events.filter { $0.made }.count }
    var missed: Int { events.count-made }

    mutating func interrupt() {
        trail = ShotTrail()
        rim = nil
        last = nil
        armed = nil
        through = nil
    }

    // Image y increases downward. Express all distances in hoop widths.
    mutating func observe(_ boxes:[Box], at time:Double) -> Bool? {
        guard time.isFinite else { return nil }
        if let (_,t) = last {
            if time == t { return nil }
            if time < t || time-t > 0.45 { interrupt() }
        }
        if let hoop = boxes.filter({ $0.cls == 1 }).max(by:{ $0.score < $1.score }) {
            if let old = rim, hypot(old.midX-hoop.rect.midX,old.midY-hoop.rect.midY) > old.width*0.65 {
                interrupt()
            }
            rim = hoop.rect
            seen = time
        }
        trail.observe(boxes,time:time)
        guard let r = rim, r.width > 1, time-seen <= 0.4,
              let ball = boxes.filter({ $0.cls == 0 }).max(by:{ $0.score < $1.score }) else { return nil }
        let p = CGPoint(x:(ball.rect.midX-r.midX)/r.width,y:(ball.rect.midY-r.midY)/r.width)
        defer { last = (p,time) }
        if let t = armed, time-t > 1.8 { armed = nil; through = nil }
        if abs(p.x) <= 1.5 && p.y <= -0.30 && p.y >= -3 {
            armed = time
            through = nil
        }
        guard armed != nil, let (a,_) = last else { return nil }
        if a.y < 0 && p.y >= 0 {
            let x = a.x + (p.x-a.x) * (-a.y)/(p.y-a.y)
            through = abs(x) <= 0.45
        }
        guard let inside = through, p.y >= 0.45, p.y > a.y else { return nil }
        armed = nil
        through = nil
        trail = ShotTrail()
        // Replaying or scrubbing the same video must not count a shot twice.
        guard !events.contains(where:{ abs($0.time-time) < 1.2 }) else { return nil }
        let hit = inside && abs(p.x) <= 0.60
        events.append((time,hit))
        return hit
    }
}

struct ShotTrail {
    private var release: (point:CGPoint, player:CGRect, time:Double)?
    private var start = 0.0
    private var last = -Double.infinity
    private(set) var points = [CGPoint]()
    private(set) var diameter: CGFloat = 0
    private(set) var clock = 0.0

    mutating func observe(_ boxes:[Box], time:Double) {
        if time < clock || time-last > 0.45 || (!points.isEmpty && time-start > 3.5) {
            self = ShotTrail()
        }
        clock = time
        guard let ball = boxes.filter({ $0.cls == 0 }).max(by:{ $0.score < $1.score }) else { return }
        let p = CGPoint(x:ball.rect.midX,y:ball.rect.midY)
        diameter = max(1,(ball.rect.width+ball.rect.height)/2)
        if let prev = points.last {
            let limit = diameter * CGFloat(3+90*max(0,time-last))
            if hypot(prev.x-p.x,prev.y-p.y) > limit {
                self = ShotTrail()
                return
            }
            if hypot(prev.x-p.x,prev.y-p.y) > diameter*0.06 { points.append(p) }
            last = time
            return
        }
        last = time
        // Infer release from a rising ball leaving the player's upper body.
        if let seed = release, time-seed.time <= 0.32 {
            let r = seed.player
            let rise = seed.point.y-p.y
            let outside = p.y < r.minY || (p.y < r.minY+r.height*0.20 && (p.x < r.minX || p.x > r.maxX))
            if outside && rise > max(diameter*0.35,r.height*0.045) &&
                abs(p.x-seed.point.x) < r.height*0.85 {
                start = time
                points = [seed.point,p]
                release = nil
                return
            }
        }
        let nearby = boxes.filter { b in
            let r = b.rect
            return b.cls == 2 && abs(p.x-r.midX) < r.width/2+diameter &&
                p.y >= r.minY-diameter && p.y < r.minY+r.height*0.43
        }
        if let player = nearby.min(by:{ abs($0.rect.midX-p.x) < abs($1.rect.midX-p.x) }) {
            if let seed = release, time-seed.time < 0.16, seed.point.y >= p.y { return }
            release = (p,player.rect,time)
        }
    }
}
