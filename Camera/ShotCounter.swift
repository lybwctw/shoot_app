import Foundation
import CoreGraphics

struct ShotCounter {
    private var rim: CGRect?
    private var seen = -Double.infinity
    private var last: (CGPoint,Double)?
    private var armed: Double?
    private var through: Bool?
    private var events: [(time:Double, made:Bool)] = []
    var made: Int { events.filter { $0.made }.count }
    var missed: Int { events.count-made }

    mutating func interrupt() {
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
        // Replaying or scrubbing the same video must not count a shot twice.
        guard !events.contains(where:{ abs($0.time-time) < 1.2 }) else { return nil }
        let hit = inside && abs(p.x) <= 0.60
        events.append((time,hit))
        return hit
    }
}
