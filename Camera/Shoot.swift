import SwiftUI
import AVFoundation

@main
struct ShootApp: App {
    var body: some Scene {
        WindowGroup { CameraScreen() }
    }
}

struct CameraScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> CameraController { CameraController() }
    func updateUIViewController(_ controller: CameraController, context: Context) {}
}

final class CameraController: UIViewController {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera.session")
    private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
    private let message = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        message.setTitleColor(.white, for: .normal)
        message.titleLabel?.numberOfLines = 0
        message.titleLabel?.textAlignment = .center
        message.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        message.addTarget(self, action: #selector(tapped), for: .touchUpInside)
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
                    session.addInput(input)
                }
                if !session.isRunning { session.startRunning() }
            }
        default:
            message.setTitle("此设备限制了相机使用", for: .normal)
        }
    }
}
