import SwiftUI
import AVFoundation
import PhotosUI

@main
struct ShootApp: App {
    var body: some Scene {
        WindowGroup { Screen().ignoresSafeArea().statusBarHidden(true) }
    }
}
struct Screen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Camera { Camera() }
    func updateUIViewController(_ controller: Camera, context: Context) {}
}

final class Camera: UIViewController, PHPickerViewControllerDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let setup = DispatchQueue(label:"session")
    let frames = DispatchQueue(label:"inference")
    let detector = Detector()
    let preview = UIImageView()
    let status = UILabel()
    let controls = UIStackView()
    let back = UIButton(type:.system)
    let pause = UIButton(type:.system)
    let busy = DispatchSemaphore(value:1)
    var enabled = true
    var generation = 0
    var player: AVPlayer?
    var output: AVPlayerItemVideoOutput?
    var link: CADisplayLink?
    var transform = CGAffineTransform.identity
    var file: URL?
    var transfer: Progress?
    var resumePlayback = false
    var loading = false
    var boxes = [Box]()
    var shots = ShotCounter()
    let scoreboard = UILabel(), rateLabel = UILabel()
    let scorePanel = UIView()
    var flashRevision = 0
    let drawer = UIScrollView()
    let gear = UIButton(type:.system), detectionButton = UIButton(type:.system)
    let actions = UIStackView()
    func updateScore(_ hit: Bool? = nil) {
        let made = shots.made, missed = shots.missed
        let rate = made+missed == 0 ? "—" : String(format:"%.0f%%",100*Double(made)/Double(made+missed))
        scoreboard.text = "命中  \(made)     未命中  \(missed)"
        rateLabel.text = "命中率  " + rate
        flashRevision += 1
        let revision = flashRevision
        let idle = UIColor.black.withAlphaComponent(0.72)
        scorePanel.layer.removeAllAnimations()
        guard let hit else { scorePanel.backgroundColor = idle; return }
        // Keep the actual background solid until the hold interval has elapsed.
        scorePanel.backgroundColor = hit ? .systemGreen : .systemRed
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { [weak self] in
            guard let self, self.flashRevision == revision else { return }
            UIView.animate(withDuration:0.35) { self.scorePanel.backgroundColor = idle }
        }
    }
    @objc func resetScore() {
        let alert = UIAlertController(title:"清空投篮统计？",message:nil,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"取消",style:.cancel))
        alert.addAction(UIAlertAction(title:"清零",style:.destructive) { _ in
            self.shots = ShotCounter()
            self.updateScore()
            self.drawBoxes()
        })
        present(alert,animated:true)
    }
    var tracker = ByteTracker()
    let trackingButton = UIButton(type:.system)
    var tracking = !UserDefaults.standard.bool(forKey:"trackingOff")
    let timing = UILabel(), elapsed = UILabel(), total = UILabel()
    let timeline = UISlider(), conf = UISlider()
    let panel = UIView(), bar = UIView()
    let trailButton = UIButton(type:.system)
    var fireEnabled = !UserDefaults.standard.bool(forKey:"hideFireTrail")
    let overlayButton = UIButton(type:.system)
    let outside = UIControl()
    var showOverlay = UserDefaults.standard.bool(forKey:"showYOLO")
    let confText = UILabel()
    var seeking = false, resumeAfterSeek = false, refresh = false
    var lastImage: CIImage?
    var seekID = 0

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscapeRight }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.contentMode = .scaleAspectFit
        view.addSubview(preview)
        status.textColor = .white
        status.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        status.font = .boldSystemFont(ofSize:15)
        status.layer.cornerRadius = 10
        status.clipsToBounds = true
        scoreboard.textColor = .white
        scoreboard.textAlignment = .center
        scoreboard.font = .monospacedDigitSystemFont(ofSize:18,weight:.bold)
        scorePanel.layer.cornerRadius = 15
        scorePanel.clipsToBounds = true
        view.addSubview(scorePanel)
        scoreboard.backgroundColor = .clear
        scorePanel.addSubview(scoreboard)
        updateScore()
        drawer.backgroundColor = UIColor(white:0.08,alpha:0.94)
        drawer.layer.cornerRadius = 18
        drawer.isHidden = true
        drawer.alwaysBounceVertical = false
        drawer.overrideUserInterfaceStyle = .dark
        outside.isHidden = true
        outside.addTarget(self,action:#selector(settings),for:.touchUpInside)
        view.addSubview(outside)
        view.addSubview(drawer)
        for row in [controls,actions] {
            row.spacing = 6
            row.distribution = .fillEqually
            drawer.addSubview(row)
        }
        drawer.addSubview(status)
        rateLabel.textColor = .white
        rateLabel.font = .boldSystemFont(ofSize:16)
        drawer.addSubview(rateLabel)
        gear.configuration = .filled()
        gear.configuration?.image = UIImage(systemName:"gearshape.fill")
        gear.configuration?.baseBackgroundColor = UIColor.black.withAlphaComponent(0.72)
        gear.accessibilityLabel = "设置"
        gear.addTarget(self,action:#selector(settings),for:.touchUpInside)
        view.addSubview(gear)
        for (button,title,action) in [(back,"相机",#selector(camera)),(pause,"暂停",#selector(playPause)),(UIButton(type:.system),"相册视频",#selector(pick)),(detectionButton,"检测开",#selector(toggle)),(UIButton(type:.system),"清零",#selector(resetScore))] {
            var config = UIButton.Configuration.filled()
            config.title = title
            config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.7)
            config.baseForegroundColor = .white
            button.configuration = config
            button.addTarget(self,action:action,for:.touchUpInside)
            let row = button === detectionButton || title == "清零" ? actions : controls
            row.addArrangedSubview(button)
        }
        trackingButton.configuration = .filled()
        trackingButton.addTarget(self,action:#selector(toggleTracking),for:.touchUpInside)
        actions.insertArrangedSubview(trackingButton,at:1)
        trackingTitle()
        pause.isHidden = true
        setupTools()
        let center = NotificationCenter.default
        center.addObserver(self,selector:#selector(active),name:UIApplication.didBecomeActiveNotification,object:nil)
        center.addObserver(self,selector:#selector(inactive),name:UIApplication.willResignActiveNotification,object:nil)
        center.addObserver(self,selector:#selector(ended(_:)),name:.AVPlayerItemDidPlayToEndTime,object:nil)
        show("准备中")
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        active()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        let safe = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx:14,dy:12)
        gear.frame = CGRect(x:safe.minX,y:safe.minY,width:46,height:46)
        scorePanel.frame = CGRect(x:view.bounds.midX-109,y:safe.maxY-46,width:218,height:46)
        scoreboard.frame = scorePanel.bounds
        scoreboard.adjustsFontSizeToFitWidth = true
        layoutTools(safe)
        outside.frame = view.bounds
        drawBoxes()
    }
    func show(_ text:String) {
        let value = "  " + text + "  "
        if status.text != value {
            status.text = value
            if drawer.isHidden && ["失败","无法","不可用","允许相机"].contains(where:{ text.contains($0) }) {
                settings()
                view.layoutIfNeeded()
                drawer.scrollRectToVisible(status.frame,animated:false)
            }
            view.setNeedsLayout()
        }
    }
    func trackingTitle() {
        trackingButton.configuration?.title = tracking ? "追踪开" : "追踪关"
        trackingButton.configuration?.baseBackgroundColor = tracking ? .systemBlue : .darkGray
        view.setNeedsLayout()
    }
    @objc func toggleTracking() {
        shots.interrupt()
        tracking.toggle()
        UserDefaults.standard.set(!tracking,forKey:"trackingOff")
        trackingTitle()
        guard !loading else { return }
        tracker = ByteTracker()
        generation += 1
        refresh = enabled && player != nil
        boxes = []
        drawBoxes()
    }
    @objc func toggle() {
        guard !loading else { return }
        enabled.toggle()
        detectionButton.configuration?.title = enabled ? "检测开" : "检测关"
        shots.interrupt()
        tracker = ByteTracker()
        timing.isHidden = true
        timing.text = nil
        refresh = enabled && player != nil
        generation += 1
        boxes = []
        drawBoxes()
        show(enabled ? "检测已开" : "检测已关")
    }
    func drawBoxes() {
        preview.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard let size = preview.image?.size else { return }
        let fit = AVMakeRect(aspectRatio:size,insideRect:preview.bounds)
        let scale = fit.width/size.width
        drawFireTrail(shots.trail,fit:fit,scale:scale)
        guard showOverlay else { return }
        for b in boxes {
            let r = b.rect.applying(CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:fit.minX,ty:fit.minY))
            let color: UIColor = [UIColor.systemOrange, .systemMint, .systemCyan][b.cls]
            let border = CALayer()
            border.frame = r
            border.borderWidth = 2
            border.borderColor = color.cgColor
            preview.layer.addSublayer(border)
            let label = CATextLayer()
            label.contentsScale = UIScreen.main.scale
            let number = b.trackID.map { "#\($0) " } ?? ""
            label.string = number + ["篮球 ","篮筐 ","集帅 "][b.cls] + String(Int(b.score*100)) + "%"
            label.fontSize = 13
            label.alignmentMode = .center
            label.foregroundColor = UIColor.black.cgColor
            label.backgroundColor = color.cgColor
            label.frame = CGRect(x:min(r.minX,preview.bounds.width-126),y:max(0,r.minY-19),width:126,height:19)
            preview.layer.addSublayer(label)
        }
    }
    @objc func inactive() {
        resumePlayback = player?.rate != 0 && player != nil
        player?.pause()
        setup.async { [session] in session.stopRunning() }
    }
    @objc func active() {
        guard viewIfLoaded?.window != nil, !loading, presentedViewController == nil, UIApplication.shared.applicationState == .active else { return }
        if player != nil {
            if resumePlayback { player?.play(); resumePlayback = false }
            return
        }
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for:.video) { [weak self] _ in DispatchQueue.main.async { self?.active() } }
        case .authorized:
            setup.async { [self] in
                if session.inputs.isEmpty {
                    let out = AVCaptureVideoDataOutput()
                    out.alwaysDiscardsLateVideoFrames = true
                    out.setSampleBufferDelegate(self,queue:DispatchQueue(label:"camera.frames"))
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.back),
                          let input = try? AVCaptureDeviceInput(device:device),session.canAddInput(input) else {
                        DispatchQueue.main.async { self.show("无法打开相机") }; return
                    }
                    session.sessionPreset = .hd1280x720
                    session.addInput(input)
                    guard session.canAddOutput(out) else {
                        session.removeInput(input)
                        DispatchQueue.main.async { self.show("相机输出不可用") }; return
                    }
                    session.addOutput(out)
                    out.connection(with:.video)?.videoOrientation = .landscapeRight
                }
                if !session.isRunning { session.startRunning() }
            }
        default: show("请在设置中允许相机，或选择相册视频")
        }
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection) {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer), busy.wait(timeout:.now()) == .success else { return }
        DispatchQueue.main.async {
            guard self.player == nil && !self.loading else { self.busy.signal(); return }
            self.process(CIImage(cvPixelBuffer:buffer),time:timestamp.isFinite ? timestamp : CACurrentMediaTime())
        }
    }
    func process(_ image:CIImage,time:Double) {
        let id = generation, detect = enabled
        let activeTracker = tracking ? tracker : nil
        let threshold = conf.value
        let firstVideoFrame = player != nil && preview.image == nil
        frames.async { [self] in
            let cg = detector.context.createCGImage(image,from:image.extent)
            if firstVideoFrame, let cg {
                DispatchQueue.main.async { [self] in
                    guard generation == id else { return }
                    preview.image = UIImage(cgImage:cg)
                    show(detect ? "正在检测" : "检测已关")
                }
            }
            let low = activeTracker == nil ? threshold : min(0.1,threshold/2)
            let raw = detect ? (try? detector.detect(image, conf:low)) : nil
            let results = raw.map { result -> Detector.Result in
                guard let activeTracker else { return result }
                let start = CACurrentMediaTime()
                let tracked = activeTracker.step(result.boxes,high:threshold,time:time)
                return Detector.Result(boxes:tracked,pre:result.pre,inference:result.inference,
                                       post:result.post+(CACurrentMediaTime()-start)*1000)
            }
            DispatchQueue.main.async { [self] in
                defer { busy.signal() }
                guard id == generation, let cg else { return }
                preview.image = UIImage(cgImage:cg)
                timing.isHidden = !showOverlay || results == nil
                boxes = results?.boxes ?? []
                if detect, let hit = shots.observe(boxes,at:time) { updateScore(hit) }
                timing.text = results.map { String(format:"  预处理 %.1f   推理 %.1f   后处理 %.1f ms  ", $0.pre,$0.inference,$0.post) }
                drawBoxes()
                let name = "YOLO26n"
                show(name + (!detect ? " · 检测已关" : results == nil ? " · 模型运行失败" : " · " + String(boxes.count) + " 个目标"))
            }
        }
    }
    @objc func pick() {
        guard !loading else { return }
        var config = PHPickerConfiguration()
        config.preferredAssetRepresentationMode = .current
        config.filter = .videos
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration:config)
        picker.delegate = self
        present(picker,animated:true)
    }
    func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
        picker.dismiss(animated:true)
        guard let provider = results.first?.itemProvider else { return }
        clearVideo()
        loading = true
        setup.async { [session] in session.stopRunning() }
        show("正在读取视频")
        let id = generation
        transfer = provider.loadInPlaceFileRepresentation(forTypeIdentifier:"public.movie") { url,_,_ in
            var copy:URL?
            if let url {
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                // Keep the picker file alive after this callback without duplicating its data.
                do {
                    do { try FileManager.default.linkItem(at:url,to:dest) }
                    catch { try FileManager.default.copyItem(at:url,to:dest) }
                    copy = dest
                } catch { copy = nil }
            }
            DispatchQueue.main.async { [copy] in
                guard self.generation == id else {
                    if let copy { try? FileManager.default.removeItem(at:copy) }
                    return
                }
                self.transfer = nil
                guard let copy else { self.loading = false; self.show("读取失败，请重新选择视频"); return }
                self.file = copy
                let asset = AVURLAsset(url:copy)
                Task { @MainActor in
                    let orientation: CGAffineTransform
                    do {
                        let tracks = try await asset.loadTracks(withMediaType:.video)
                        guard let track = tracks.first else { throw CocoaError(.fileReadUnknown) }
                        orientation = try await track.load(.preferredTransform)
                    } catch {
                        guard self.generation == id else { return }
                        self.clearVideo()
                        self.show("视频无法打开，请重新选择")
                        return
                    }
                    guard self.generation == id else { return }
                    self.loading = false
                    self.transform = orientation
                    let item = AVPlayerItem(asset:asset)
                    let out = AVPlayerItemVideoOutput(pixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
                    item.add(out)
                    self.output = out
                    self.player = AVPlayer(playerItem:item)
                    try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
                    self.player?.isMuted = false
                    self.pause.isHidden = false
                    self.pause.configuration?.title = "暂停"
                    self.view.setNeedsLayout()
                    self.link = CADisplayLink(target:self,selector:#selector(self.tick))
                    self.link?.add(to:.main,forMode:.common)
                    self.player?.play()
                }
            }
        }
    }
    @objc func tick() {
        guard let output,let player else { return }
        if player.currentItem?.status == .failed { show("播放失败，请重新选择视频"); return }
        let time = player.currentTime()
        guard !seeking else { return }
        updateTime(time.seconds)
        if refresh, let lastImage, player.rate == 0 {
            guard busy.wait(timeout:.now()) == .success else { return }
            refresh = false
            process(lastImage,time:time.seconds)
            return
        }
        guard output.hasNewPixelBuffer(forItemTime:time),busy.wait(timeout:.now()) == .success else { return }
        guard let buffer = output.copyPixelBuffer(forItemTime:time,itemTimeForDisplay:nil) else { busy.signal(); return }
        let t = transform
        let image = CIImage(cvPixelBuffer:buffer).transformed(by:CGAffineTransform(a:t.a,b:-t.b,c:-t.c,d:t.d,tx:0,ty:0))
        let frame = image.transformed(by:CGAffineTransform(translationX:-image.extent.minX,y:-image.extent.minY))
        lastImage = frame
        refresh = false
        process(frame,time:time.seconds)
    }
    @objc func ended(_ note:Notification) {
        guard let item = note.object as? AVPlayerItem,item === player?.currentItem else { return }
        pause.configuration?.title = "重播"
    }
    @objc func playPause() {
        guard let player else { return }
        if player.rate == 0 {
            if pause.configuration?.title == "重播" {
                shots.interrupt()
                tracker = ByteTracker()
                generation += 1
                player.seek(to:.zero)
            }
            player.play()
            pause.configuration?.title = "暂停"
        } else {
            player.pause()
            pause.configuration?.title = "继续"
        }
    }
    func clearVideo() {
        shots = ShotCounter()
        updateScore()
        tracker = ByteTracker()
        pause.isEnabled = true
        seekID += 1
        seeking = false
        lastImage = nil
        refresh = false
        timing.isHidden = true
        timing.text = nil
        timeline.value = 0
        timeline.isEnabled = false
        elapsed.text = "00:00"
        total.text = "--:--"
        generation += 1
        transfer?.cancel()
        transfer = nil
        loading = false
        link?.invalidate()
        link = nil
        player?.pause()
        if player != nil {
            player = nil
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        }
        output = nil
        if let file { try? FileManager.default.removeItem(at:file) }
        file = nil
        pause.isHidden = true
        preview.image = nil
        boxes = []
        view.setNeedsLayout()
    }
    @objc func camera() {
        clearVideo()
        active()
    }
}

