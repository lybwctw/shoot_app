import Foundation
import CoreGraphics
func box(_ x: CGFloat, _ score: Float, _ cls: Int = 0) -> Box {
    Box(rect:CGRect(x:x,y:0,width:24,height:24),cls:cls,score:score)
}
let tracker = ByteTracker()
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
