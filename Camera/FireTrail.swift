import UIKit

extension Camera {
    func drawFireTrail(_ trail: ShotTrail, fit: CGRect, scale: CGFloat) {
        guard fireEnabled, trail.points.count > 1 else { return }
        let points = trail.points.map { CGPoint(x:$0.x*scale+fit.minX,y:$0.y*scale+fit.minY) }
        let tip = points[points.count-1]
        let radius = max(4,min(24,trail.diameter*scale*0.5))
        let phase = CGFloat(trail.clock.truncatingRemainder(dividingBy:100))*23
        let group = CALayer()
        group.frame = fit
        group.bounds = fit
        group.masksToBounds = true
        preview.layer.addSublayer(group)
        func stroke(_ path: UIBezierPath, _ color: UIColor, _ width: CGFloat) {
            let layer = CAShapeLayer()
            layer.path = path.cgPath
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
            layer.lineCap = .round
            layer.lineJoin = .round
            group.addSublayer(layer)
        }
        let arc = UIBezierPath(), bolt = UIBezierPath(), sparks = UIBezierPath()
        arc.move(to:points[0])
        bolt.move(to:points[0])
        for index in 1..<points.count {
            let a = points[index-1], b = points[index]
            arc.addLine(to:b)
            let dx = b.x-a.x, dy = b.y-a.y
            let length = max(0.1,hypot(dx,dy))
            let count = min(16,1+Int(length/6))
            for j in 1...count {
                let t = CGFloat(j)/CGFloat(count)
                let u = (CGFloat(index-1)+t)/CGFloat(points.count-1)
                let wave = sin(CGFloat(index*13+j*7)*4.17+phase)
                let offset = wave*radius*(0.15+0.36*u)
                let x = a.x+t*dx-offset*dy/length
                let y = a.y+t*dy+offset*dx/length
                bolt.addLine(to:CGPoint(x:x,y:y))
                if wave > 0.79 || wave < -0.79 {
                    sparks.move(to:CGPoint(x:x,y:y))
                    let reach = radius*(0.4+u)
                    sparks.addLine(to:CGPoint(x:x-reach*(dx+wave*dy)/length,
                                               y:y-reach*(dy-wave*dx)/length))
                }
            }
        }
        stroke(arc,UIColor.red.withAlphaComponent(0.25),radius*1.55)
        stroke(arc,UIColor.systemOrange.withAlphaComponent(0.65),radius*0.66)
        stroke(sparks,.systemYellow,1.4)
        stroke(bolt,.systemOrange,4)
        stroke(bolt,UIColor(red:1,green:1,blue:0.8,alpha:1),1.6)
        let halo = UIBezierPath(arcCenter:tip,radius:radius*1.12,startAngle:0,endAngle:2*CGFloat.pi,clockwise:true)
        stroke(halo,UIColor.systemOrange.withAlphaComponent(0.55),radius*0.62)
        stroke(halo,.systemYellow,1.6)
    }
}
