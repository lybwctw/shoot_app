import Foundation
import CoreGraphics
func box(_ x: CGFloat, _ score: Float, _ cls: Int = 0) -> Box {
    Box(rect:CGRect(x:x,y:0,width:24,height:24),cls:cls,score:score)
}
let tracker = ByteTracker(singleCourt:false)
func ids(_ frame: Int, _ boxes: [Box]) -> [Int] {
    tracker.step(boxes,high:0.4,time:Double(frame)/30).compactMap { $0.trackID }
}
precondition(ids(0,[box(0,0.2)]).isEmpty)
precondition(ids(1,[box(0,0.9),box(0,0.8,1)]) == [1,2])
precondition(ids(2,[box(0,0.9,1),box(2,0.2)]) == [2,1])
precondition(ids(3,[]).isEmpty)
precondition(ids(4,[box(5,0.9)]) == [1])
precondition(ids(5,[box(6,0.9),box(7,0.7)]) == [1,3])
precondition(ids(60,[box(6,0.9)]) == [4])
print("ByteTrack checks passed")

// Fast flight with disjoint detections, a weak recovery, then a deflection.
let flight = ByteTracker(singleCourt:false)
func ballID(_ frame: Int, _ x: CGFloat?, _ confidence: Float = 0.8) -> Int? {
    let detections = x.map { [box($0,confidence)] } ?? []
    return flight.step(detections,high:0.4,time:Double(frame)/30).first?.trackID
}
precondition(ballID(0,0) == 1)
precondition(ballID(1,42) == 1)
precondition(ballID(2,nil) == nil)
precondition(ballID(3,120,0.2) == 1)
precondition(ballID(4,150) == 1)
for n in 5...23 { precondition(ballID(n,nil) == nil) }
precondition(ballID(24,179) == 1)
precondition(ballID(25,900) == 2)
let pair = ByteTracker(singleCourt:false)
for i in 0..<10 {
    let x = CGFloat(i)*28
    let b = pair.step([box(x,0.9),box(520-x,0.7)],high:0.4,time:Double(i)/30)
    precondition(b.map { $0.trackID ?? 0 } == [1,2])
}

// Two rebounds, including a missed frame and a low-score return.
let bounce = ByteTracker()
let heights: [CGFloat?] = [100,135,170,145,122,108,100,105,118,140,170,nil,124,108]
for (i,y) in heights.enumerated() {
    let detections = y.map { [Box(rect:CGRect(x:CGFloat(i)*3,y:$0,width:24,height:24),cls:0,score:i == 12 ? 0.18 : 0.8)] } ?? []
    let result = bounce.step(detections,high:0.25,time:Double(i)/30)
    if y != nil { precondition(result.first?.trackID == 1) }
}

// The rim can appear first. Duplicate candidates must never spawn another ID.
let court = ByteTracker()
precondition(court.step([box(80,0.8,1)],high:0.25,time:0).first?.trackID == 2)
let scene = court.step([box(400,0.9),box(200,0.7),box(80,0.8,1),box(300,0.7,1)],high:0.25,time:0.04)
precondition(scene.count == 2 && scene.allSatisfy { $0.trackID == $0.cls+1 })
let jump = court.step([box(1200,0.9)],high:0.25,time:0.08)
precondition(jump.count == 1 && jump.first?.trackID == 1)
precondition(court.step([],high:0.25,time:2).isEmpty)
let recovered = court.step([box(0,0.8),box(200,0.9,1),box(400,0.7,2),box(600,0.6,2)],high:0.25,time:10)
precondition(recovered.count == 4 && Set(recovered.compactMap { $0.trackID }) == Set([1,2,3,4]))
precondition(recovered.filter { $0.cls < 2 }.allSatisfy { $0.trackID == $0.cls+1 })

var shots = ShotCounter()
func sample(_ x: CGFloat,_ y: CGFloat,_ time: Double) -> Bool? {
    let hoop = Box(rect:CGRect(x:50,y:90,width:100,height:20),cls:1,score:0.95)
    let ball = Box(rect:CGRect(x:x-10,y:y-10,width:20,height:20),cls:0,score:0.9)
    return shots.observe([ball,hoop],at:time)
}
precondition(sample(100,180,0) == nil)
precondition(sample(100,40,0.1) == nil)
precondition(sample(100,110,0.2) == nil)
precondition(sample(105,160,0.3) == true)
shots.interrupt()
precondition(sample(100,40,0.1) == nil)
precondition(sample(100,160,0.3) == nil)
precondition(sample(180,40,2) == nil)
precondition(sample(190,160,2.2) == false)
precondition(sample(100,40,4) == nil)
precondition(sample(100,160,5) == nil)
precondition(sample(100,40,6) == nil)
precondition(sample(100,110,6.1) == nil)
precondition(sample(190,160,6.2) == false)
precondition(shots.made == 1 && shots.missed == 2)

// A narrow, slowly moving player should survive frame loss, a posture
// change and weak recovery without forcing all players to share one ID.
func person(_ x: CGFloat, _ h: CGFloat = 160, _ score: Float = 0.8) -> Box {
    Box(rect:CGRect(x:x,y:220-h,width:40,height:h),cls:2,score:score)
}
let people = ByteTracker()
func peopleIDs(_ t: Double, _ boxes: [Box]) -> [Int] {
    people.step(boxes,high:0.25,time:t).sorted { $0.rect.midX < $1.rect.midX }.compactMap { $0.trackID }
}
precondition(peopleIDs(0,[person(20),person(340,160,0.7)]) == [3,4])
precondition(peopleIDs(0.1,[person(340),person(60,110)]) == [3,4])
for i in 1...45 { precondition(peopleIDs(0.1+Double(i)/60,[]).isEmpty) }
precondition(peopleIDs(0.9,[person(68,125,0.16),person(335)]) == [3,4])
precondition(peopleIDs(2.9,[person(330),person(75)]) == [3,4])
precondition(peopleIDs(3.0,[person(800)]) == [5])
precondition(peopleIDs(6,[person(75)]) == [6])

// A dormant neighbour is closer on every other frame. It must not steal
// the only visible player's detection, even with alternating scores.
let neighbours = ByteTracker()
func visible(_ frame: Int, _ boxes: [Box]) -> [Int] {
    neighbours.step(boxes,high:0.25,time:Double(frame)/30).compactMap { $0.trackID }.sorted()
}
precondition(visible(0,[person(30,160,0.95),person(52)]) == [3,4])
precondition(visible(1,[person(31)]) == [3])
for i in 2...24 {
    let x: CGFloat = i.isMultiple(of:2) ? 52 : 31
    let confidence: Float = i.isMultiple(of:3) ? 0.18 : 0.8
    precondition(visible(i,[person(x,160,confidence)]) == [3])
}
precondition(visible(25,[person(31),person(53)]) == [3,4])
let duplicate = ByteTracker()
for i in 0..<30 {
    let a: Float = i.isMultiple(of:2) ? 0.95 : 0.65
    let tracked = duplicate.step([person(10,160,a),person(12)],high:0.25,time:Double(i)/30)
    precondition(tracked.count == 1 && tracked.first?.trackID == 3)
}

var flightStats = ShotCounter()
func toss(_ y: CGFloat, _ t: Double, player: Bool = true) -> Bool? {
    var objects = [Box(rect:CGRect(x:90,y:y-10,width:20,height:20),cls:0,score:0.9),
                   Box(rect:CGRect(x:50,y:90,width:100,height:20),cls:1,score:0.8)]
    if player { objects.append(person(80,100)) }
    return flightStats.observe(objects,at:t)
}
precondition(toss(205,0) == nil && toss(180,0.1) == nil)
precondition(flightStats.trail.points.isEmpty)
precondition(toss(134,0.2) == nil && toss(105,0.3) == nil)
precondition(flightStats.trail.points.count == 2)
precondition(toss(58,0.4,player:false) == nil)
precondition(toss(160,0.6,player:false) == true)
precondition(flightStats.trail.points.isEmpty)
precondition(toss(130,2) == nil && toss(95,2.1) == nil)
precondition(!flightStats.trail.points.isEmpty)
flightStats.interrupt()
precondition(flightStats.trail.points.isEmpty)
