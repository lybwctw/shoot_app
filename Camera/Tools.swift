import UIKit
import AVFoundation

extension Camera {
    func setupTools() {
        for v in [bar,panel] {
            drawer.addSubview(v)
            v.backgroundColor = UIColor.black.withAlphaComponent(0.78)
            v.layer.cornerRadius = 10
            v.clipsToBounds = true
        }
        timing.adjustsFontSizeToFitWidth = true
        timing.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        timing.layer.cornerRadius = 10
        timing.clipsToBounds = true
        view.insertSubview(timing,belowSubview:outside)
        overlayButton.configuration = .filled()
        overlayButton.addTarget(self,action:#selector(toggleOverlay),for:.touchUpInside)
        panel.addSubview(overlayButton)
        trailButton.configuration = .filled()
        trailButton.addTarget(self,action:#selector(toggleFire),for:.touchUpInside)
        panel.addSubview(trailButton)
        syncOverlay()
        for label in [timing,elapsed,total,confText] {
            label.textColor = .white
            label.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
            label.textAlignment = .center
        }
        for v in [elapsed,total,timeline] as [UIView] { bar.addSubview(v) }
        for v in [confText,conf] as [UIView] { panel.addSubview(v) }
        conf.minimumValue = 0.01
        conf.value = (UserDefaults.standard.object(forKey:"conf") as? NSNumber)?.floatValue ?? 0.25
        conf.accessibilityLabel = "置信度"
        conf.addTarget(self,action:#selector(adjust(_:)),for:.valueChanged)
        labels()
        timeline.accessibilityLabel = "视频进度"
        timeline.addTarget(self,action:#selector(beginSeek),for:.touchDown)
        timeline.addTarget(self,action:#selector(scrub),for:.valueChanged)
        timeline.addTarget(self,action:#selector(finishSeek),for:[.touchUpInside,.touchUpOutside,.touchCancel])
    }

    func layoutTools(_ safe:CGRect) {
        drawer.frame = CGRect(x:safe.minX+54,y:safe.minY,width:354,height:safe.height-54)
        rateLabel.frame = CGRect(x:14,y:6,width:326,height:30)
        controls.frame = CGRect(x:12,y:40,width:330,height:44)
        bar.isHidden = player == nil
        bar.frame = CGRect(x:12,y:90,width:330,height:44)
        elapsed.frame = CGRect(x:0,y:0,width:66,height:44)
        total.frame = CGRect(x:264,y:0,width:66,height:44)
        timeline.frame = CGRect(x:68,y:0,width:194,height:44)
        let y: CGFloat = bar.isHidden ? 90 : 140
        actions.frame = CGRect(x:12,y:y,width:330,height:44)
        panel.frame = CGRect(x:12,y:y+50,width:330,height:144)
        status.adjustsFontSizeToFitWidth = true
        status.textAlignment = .center
        status.frame = CGRect(x:12,y:y+200,width:330,height:32)
        let available = drawer.isHidden ? safe.width-56 : safe.width-418
        let width = min(360, max(0,available))
        timing.frame = CGRect(x:safe.maxX-width,y:safe.minY,width:width,height:38)
        timing.isHidden = !showOverlay || timing.text == nil
        drawer.contentSize = CGSize(width:354,height:y+244)
        trailButton.frame = CGRect(x:10,y:47,width:310,height:42)
        overlayButton.frame = CGRect(x:10,y:95,width:310,height:42)
        confText.frame = CGRect(x:0,y:3,width:144,height:44)
        conf.frame = CGRect(x:144,y:3,width:170,height:44)
    }

    @objc func settings() {
        drawer.isHidden.toggle()
        outside.isHidden = drawer.isHidden
        gear.configuration?.image = UIImage(systemName:drawer.isHidden ? "gearshape.fill" : "xmark")
        gear.accessibilityLabel = drawer.isHidden ? "设置" : "关闭设置"
        if !drawer.isHidden { drawer.setContentOffset(.zero,animated:false) }
        view.setNeedsLayout()
        drawBoxes()
    }
    @objc func toggleOverlay() {
        showOverlay.toggle()
        UserDefaults.standard.set(showOverlay,forKey:"showYOLO")
        syncOverlay()
        drawBoxes()
    }
    @objc func toggleFire() {
        fireEnabled.toggle()
        UserDefaults.standard.set(!fireEnabled,forKey:"hideFireTrail")
        syncOverlay()
        drawBoxes()
    }
    func syncOverlay() {
        trailButton.configuration?.title = fireEnabled ? "投篮特效  ·  开" : "投篮特效  ·  关"
        trailButton.configuration?.baseBackgroundColor = fireEnabled ? .systemOrange : .darkGray
        overlayButton.configuration?.title = showOverlay ? "隐藏 YOLO 标签和耗时" : "显示 YOLO 标签和耗时"
        overlayButton.configuration?.baseBackgroundColor = showOverlay ? .systemBlue : .darkGray
        timing.isHidden = !showOverlay || timing.text == nil
    }
    func labels() {
        confText.text = String(format:"置信度 Conf %.2f",conf.value)
    }
    @objc func adjust(_ slider:UISlider) {
        slider.value = (slider.value*100).rounded()/100
        UserDefaults.standard.set(slider.value,forKey:"conf")
        labels()
        if enabled && player != nil && !loading {
            generation += 1
            refresh = true
        }
    }

    func clockText(_ seconds:Double) -> String {
        let n = Int(max(0,seconds))
        return String(format:"%02d:%02d",n/60,n%60)
    }
    func updateTime(_ seconds:Double) {
        guard let duration = player?.currentItem?.duration.seconds, duration.isFinite,
              duration > 0, seconds.isFinite else { return }
        timeline.isEnabled = true
        timeline.maximumValue = Float(duration)
        timeline.value = Float(seconds)
        elapsed.text = clockText(seconds)
        total.text = clockText(duration)
    }
    @objc func beginSeek() {
        guard let player else { return }
        shots.interrupt()
        tracker = ByteTracker()
        if !seeking { resumeAfterSeek = player.rate > 0 }
        seekID += 1
        seeking = true
        generation += 1
        player.pause()
        pause.isEnabled = false
        boxes = []
        drawBoxes()
        timing.text = nil
        lastImage = nil
        refresh = false
    }
    @objc func scrub() {
        elapsed.text = clockText(Double(timeline.value))
        if !seeking { beginSeek(); finishSeek() }
    }
    @objc func finishSeek() {
        guard let player, seeking else { return }
        let token = seekID
        let target = min(Double(timeline.value),max(0,Double(timeline.maximumValue)-0.05))
        player.seek(to:CMTime(seconds:target,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] done in
            DispatchQueue.main.async {
                guard let self, self.seekID == token else { return }
                self.seeking = false
                self.pause.isEnabled = true
                if done && self.resumeAfterSeek && UIApplication.shared.applicationState == .active { player.play() }
                self.pause.configuration?.title = player.rate > 0 ? "暂停" : "继续"
            }
        }
    }
}
