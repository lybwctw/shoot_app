import SwiftUI
import AVFoundation
import CoreImage

@main
struct ShootApp: App {
    var body: some Scene {
        WindowGroup { CameraScreen().ignoresSafeArea() }
    }
}

struct CameraScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> CameraController { CameraController() }
    func updateUIViewController(_ controller: CameraController, context: Context) {}
}

final class CameraController: UIViewController {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera.session")
    private let preview = UIImageView()
    private let frames = DispatchQueue(label: "camera.frames")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let pending = DispatchSemaphore(value: 1)
    private var grayscale = false // Accessed only on frames.
    private let message = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.contentMode = .scaleAspectFill
        preview.clipsToBounds = true
        view.addSubview(preview)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        message.setTitleColor(.white, for: .normal)
        message.titleLabel?.numberOfLines = 0
        message.titleLabel?.textAlignment = .center
        message.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        message.isUserInteractionEnabled = false
        view.addSubview(message)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(start), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(stop), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(failed), name: AVCaptureSession.runtimeErrorNotification, object: session)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        message.frame = view.bounds.insetBy(dx: 24, dy: 60)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stop()
    }

    @objc private func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    @objc private func tapped() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
        } else if message.currentTitle == nil && preview.image != nil {
            frames.async { self.grayscale.toggle() }
        } else {
            start()
        }
    }

    @objc private func failed() {
        DispatchQueue.main.async { [weak self] in
            self?.message.setTitle("相机无法启动，轻点重试", for: .normal)
        }
    }

    @objc private func start() {
        guard viewIfLoaded?.window != nil, UIApplication.shared.applicationState == .active else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                DispatchQueue.main.async { self?.start() }
            }
        case .denied:
            message.setTitle("需要相机权限\n轻点这里，去设置中打开相机", for: .normal)
        case .authorized:
            message.setTitle(nil, for: .normal)
            queue.async { [weak self, session] in
                if session.inputs.isEmpty {
                    guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: camera),
                          session.canAddInput(input) else {
                        self?.failed()
                        return
                    }
                    session.beginConfiguration()
                    if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
                    session.addInput(input)
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    output.setSampleBufferDelegate(self, queue: self?.frames)
                    guard session.canAddOutput(output) else {
                        session.removeInput(input)
                        session.commitConfiguration()
                        self?.failed()
                        return
                    }
                    session.addOutput(output)
                    session.commitConfiguration()
                }
                if !session.isRunning { session.startRunning() }
            }
        default:
            message.setTitle("此设备限制了相机使用", for: .normal)
        }
    }
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              pending.wait(timeout: .now()) == .success else { return }
        // The rear camera delivers landscape buffers. This app is portrait-only.
        var image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        if grayscale {
            image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        }
        guard let frame = context.createCGImage(image, from: image.extent) else {
            pending.signal()
            return
        }
        DispatchQueue.main.async { [weak self, pending] in
            self?.preview.image = UIImage(cgImage: frame)
            pending.signal()
        }
    }
}
