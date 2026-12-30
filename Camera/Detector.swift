import UIKit
import CoreML
import CoreImage

final class Detector {
    let context = CIContext(options: [.cacheIntermediates:false])
    lazy var model: MLModel? = Bundle.main.url(forResource:"best", withExtension:"mlmodelc").flatMap { try? MLModel(contentsOf:$0) }

    struct Result {
        let boxes: [Box]
        let pre, inference, post: Double
    }

    func detect(_ image: CIImage, conf: Float) throws -> Result {
        guard let model else { throw CocoaError(.fileReadUnknown) }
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
        // YOLO26 end-to-end: x1, y1, x2, y2, confidence, class in letterboxed pixels.
        guard let a = result.featureValue(for:"var_1443")?.multiArrayValue,
              a.shape.map({ $0.intValue }) == [1,1000,6], a.dataType == .float32 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let p = a.dataPointer.assumingMemoryBound(to:Float.self)
        let row = a.strides[1].intValue, col = a.strides[2].intValue
        var boxes = [Box]()
        for i in 0..<1000 {
            let j = i*row, score = p[j+4*col], cls = p[j+5*col]
            guard score >= conf, cls == 0 || cls == 1 || cls == 2 else { continue }
            let x = p[j], y = p[j+col]
            let rect = CGRect(x:(CGFloat(x)-dx)/scale,y:(CGFloat(y)-dy)/scale,
                              width:CGFloat(p[j+2*col]-x)/scale,
                              height:CGFloat(p[j+3*col]-y)/scale).intersection(image.extent)
            if !rect.isEmpty { boxes.append(Box(rect:rect,cls:Int(cls),score:score)) }
        }
        return Result(boxes:boxes, pre:(ready-start)*1000, inference:(predicted-ready)*1000,
                      post:(CACurrentMediaTime()-predicted)*1000)
    }
}
