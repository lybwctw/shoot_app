import UIKit
import CoreML
import CoreImage

struct Box {
    let rect: CGRect
    let cls: Int
    let score: Float
}

final class Detector {
    lazy var directModel: MLModel? = Bundle.main.url(forResource:"EndToEnd", withExtension:"mlmodelc").flatMap { try? MLModel(contentsOf:$0) }
    let context = CIContext(options: [.cacheIntermediates:false])
    lazy var model: MLModel? = Bundle.main.url(forResource:"best", withExtension:"mlmodelc").flatMap { try? MLModel(contentsOf:$0) }

    struct Result {
        let boxes: [Box]
        let pre, inference, post: Double
    }

    func detect(_ image: CIImage, conf: Float, iou: CGFloat, direct: Bool) throws -> Result {
        guard let model = direct ? directModel : self.model else { throw CocoaError(.fileReadUnknown) }
        let start = CACurrentMediaTime()
        let size = image.extent.size
        let scale = 640 / max(size.width,size.height)
        let dx = (640-size.width*scale)/2, dy = (640-size.height*scale)/2
        let scaled = image.transformed(by:CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:dx,ty:dy))
        let gray = CIImage(color:CIColor(red:0.447,green:0.447,blue:0.447))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil,640,640,kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [String:Any]()] as CFDictionary,&buffer)
        guard let buffer else { throw CocoaError(.fileReadUnknown) }
        context.render(scaled.composited(over:gray).cropped(to:CGRect(x:0,y:0,width:640,height:640)),to:buffer)
        let input = try MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(pixelBuffer:buffer)])
        let ready = CACurrentMediaTime()
        let result = try model.prediction(from:input)
        let predicted = CACurrentMediaTime()
        if direct {
            // YOLO26 end-to-end: x1, y1, x2, y2, confidence, class in letterboxed pixels.
            guard let a = result.featureValue(for:"var_1442")?.multiArrayValue,
                  a.shape.map({ $0.intValue }) == [1,1000,6], a.dataType == .float32 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let p = a.dataPointer.assumingMemoryBound(to:Float.self)
            let row = a.strides[1].intValue, col = a.strides[2].intValue
            var boxes = [Box]()
            for i in 0..<1000 {
                let j = i*row, score = p[j+4*col], cls = p[j+5*col]
                guard score >= conf, cls == 0 || cls == 1 else { continue }
                let x = p[j], y = p[j+col]
                let rect = CGRect(x:(CGFloat(x)-dx)/scale,y:(CGFloat(y)-dy)/scale,
                                  width:CGFloat(p[j+2*col]-x)/scale,
                                  height:CGFloat(p[j+3*col]-y)/scale).intersection(image.extent)
                if !rect.isEmpty { boxes.append(Box(rect:rect,cls:Int(cls),score:score)) }
            }
            return Result(boxes:boxes, pre:(ready-start)*1000, inference:(predicted-ready)*1000,
                          post:(CACurrentMediaTime()-predicted)*1000)
        }
        guard let a = result.featureValue(for:"var_1405")?.multiArrayValue,
              a.shape.map({ $0.intValue }) == [1,6,8400], a.dataType == .float32 else { throw CocoaError(.fileReadCorruptFile) }
        let p = a.dataPointer.assumingMemoryBound(to:Float.self)
        let s = a.strides[1].intValue, t = a.strides[2].intValue
        var candidates = [Box]()
        for i in 0..<8400 {
            let j = i*t
            let ball = p[j+4*s], hoop = p[j+5*s], score = max(ball,hoop)
            guard score >= conf else { continue }
            let w = CGFloat(p[j+2*s]), h = CGFloat(p[j+3*s])
            let rect = CGRect(x:(CGFloat(p[j])-w/2-dx)/scale,y:(CGFloat(p[j+s])-h/2-dy)/scale,width:w/scale,height:h/scale).intersection(image.extent)
            if !rect.isEmpty { candidates.append(Box(rect:rect,cls:ball >= hoop ? 0 : 1,score:score)) }
        }
        var kept = [Box]()
        for b in candidates.sorted(by:{ $0.score > $1.score }).prefix(500) {
            let duplicate = kept.contains { other in
                guard b.cls == other.cls else { return false }
                let r = b.rect.intersection(other.rect)
                if r.isNull { return false }
                let area = r.width*r.height
                return area > iou*(b.rect.width*b.rect.height+other.rect.width*other.rect.height-area)
            }
            if !duplicate { kept.append(b) }
            if kept.count >= 30 { break }
        }
        return Result(boxes:kept, pre:(ready-start)*1000, inference:(predicted-ready)*1000,
                      post:(CACurrentMediaTime()-predicted)*1000)
    }
}
