import SwiftUI
import AVFoundation
import Combine

/// All blocking session work runs on this queue. Each shutter request has
/// its own AVFoundation ID, including a request cancelled during processing.
private final class AttachmentCameraSession: NSObject, AVCapturePhotoCaptureDelegate {
    struct Capabilities {
        var flash: [AVCaptureDevice.FlashMode]
        var canSwitch: Bool
    }
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "layolink.attachment.camera", qos: .userInitiated)
    private let output = AVCapturePhotoOutput()
    private var input: AVCaptureDeviceInput?
    private var pendingID: Int64?
    private var result: Data?
    private var completion: (@MainActor (Data?) -> Void)?

    func start(front: Bool, completion: @escaping @MainActor (Capabilities?) -> Void) {
        queue.async { [self] in
            let position: AVCaptureDevice.Position = front ? .front : .back
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                  let next = try? AVCaptureDeviceInput(device: device) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            session.beginConfiguration()
            session.sessionPreset = .photo
            if let input { session.removeInput(input) }
            input = nil
            if session.canAddInput(next) {
                session.addInput(next)
                input = next
            }
            if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            guard input != nil, session.outputs.contains(output) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            if !session.isRunning { session.startRunning() }
            let other: AVCaptureDevice.Position = front ? .back : .front
            let alternate = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: other)
            let state = session.isRunning ? Capabilities(flash: output.supportedFlashModes, canSwitch: alternate != nil) : nil
            DispatchQueue.main.async { completion(state) }
        }
    }
    func stop() {
        queue.async { [self] in
            pendingID = nil
            completion = nil
            result = nil
            if session.isRunning { session.stopRunning() }
        }
    }
    func shoot(_ flash: AVCaptureDevice.FlashMode, completion: @escaping @MainActor (Data?) -> Void) {
        queue.async { [self] in
            guard pendingID == nil, session.isRunning, let connection = output.connection(with: .video),
                  connection.isActive else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let settings = AVCapturePhotoSettings()
            if output.supportedFlashModes.contains(flash) { settings.flashMode = flash }
            // Portrait iPhone host, matching the preview layer.
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            pendingID = settings.uniqueID
            result = nil
            self.completion = completion
            output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let bytes = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            if pendingID == id { result = bytes }
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async { [self] in
            guard pendingID == id, let callback = completion else { return }
            let data = error == nil ? result : nil
            pendingID = nil
            result = nil
            completion = nil
            DispatchQueue.main.async { callback(data) }
        }
    }
}

private struct AttachmentViewfinder: UIViewRepresentable {
    let session: AVCaptureSession
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var video: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.video.videoGravity = .resizeAspectFill
        view.video.session = session
        return view
    }
    func updateUIView(_ view: Preview, context: Context) {
        if let connection = view.video.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }
}

struct AssistantCamera: View {
    let single: Bool
    let finish: ([AssistantAttachmentSource]) -> Void
    @Environment(\.scenePhase) private var scene
    @State private var pipeline = AttachmentCameraSession()
    @State private var capability: AttachmentCameraSession.Capabilities?
    @State private var front = false
    @State private var flash: AVCaptureDevice.FlashMode = .auto
    @State private var album = false
    @State private var taking = false
    @State private var delivered = false
    @State private var ticket = UUID()
    @State private var shot: Data?
    @State private var problem: String?
    @State private var permissionPending = false
    private var usable: Bool { capability != nil && !taking && !album && !delivered && scene == .active }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let shot, let image = UIImage(data: shot) {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("拍摄预览")
            } else {
                AttachmentViewfinder(session: pipeline.session).ignoresSafeArea()
                    .opacity(capability == nil ? 0 : 1).accessibilityHidden(true)
                if let problem {
                    VStack(spacing: 16) {
                        Text(problem).multilineTextAlignment(.center)
                        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                            Button("系统设置") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }.hitArea(88, 44)
                        } else if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
                            Button("重试") { start() }.hitArea(88, 44)
                        }
                    }.padding(.horizontal, 32).cxID("assistant.camera.unavailable")
                } else if capability == nil || taking {
                    ProgressView().tint(.white).accessibilityLabel(taking ? "正在拍摄" : "正在启动相机")
                }
            }
            VStack {
                HStack {
                    key("xmark", "关闭相机") { complete([]) }.cxID("assistant.camera.close")
                    Spacer()
                    if shot == nil { flashMenu }
                }
                Spacer()
                if let shot {
                    HStack {
                        Button("重拍") { self.shot = nil; start() }
                            .hitArea(72, 48).cxID("assistant.camera.retake")
                        Spacer()
                        Button("使用照片") { complete([.capture(shot)]) }
                            .hitArea(100, 48).cxID("assistant.camera.use")
                    }.padding(.horizontal, 12).background(.black.opacity(0.8), in: Capsule())
                } else {
                    controls
                }
            }.padding(.horizontal, 18).padding(.vertical, 12)
        }
        .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .task { await requestPermission() }
        .sheet(isPresented: $album, onDismiss: { if !delivered { start() } }) {
            AssistantPhotoPicker(multiple: !single) { providers in
                guard !delivered else { return }
                album = false
                if !providers.isEmpty { complete(providers.map(AssistantAttachmentSource.photo)) }
            }.ignoresSafeArea()
        }
        .onChange(of: scene) { _, state in
            if state == .active && !permissionPending { start() }
            else if state != .active { stop() }
        }
        .task(id: taking) {
            guard taking else { return }
            let current = ticket
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard taking, current == ticket, !delivered else { return }
            stop()
            problem = "拍摄超时，请重试或从相册选择。"
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification, object: pipeline.session)
            .receive(on: RunLoop.main)) { _ in
            guard !delivered, shot == nil, !album else { return }
            stop()
            problem = "取景被系统中断，请重试或从相册选择。"
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification, object: pipeline.session)
            .receive(on: RunLoop.main)) { _ in
            guard !delivered, shot == nil, !album else { return }
            stop()
            problem = "相机暂时不可用，请重试或从相册选择。"
        }
        .onDisappear { stop() }
    }
    private func key(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .frame(width: 48, height: 48).background(.black.opacity(0.72), in: Circle())
        }.accessibilityLabel(label)
    }
    private var controls: some View {
        HStack {
            key("photo.on.rectangle", "相册") { stop(); album = true }
                .disabled(taking).cxID("assistant.camera.album")
            Spacer()
            Button { takePhoto() } label: {
                Circle().fill(.white).frame(width: 62, height: 62)
                    .padding(5).overlay { Circle().stroke(.white, lineWidth: 3) }
                    .padding(3).background(.black.opacity(0.5), in: Circle())
            }.accessibilityLabel("快门").disabled(!usable).opacity(usable ? 1 : 0.45).cxID("assistant.camera.shutter")
            Spacer()
            key("camera.rotate", "切换前后镜头") { front.toggle(); start() }
                .disabled(!usable || capability?.canSwitch != true).cxID("assistant.camera.flip")
        }.padding(.bottom, 8)
    }
    private var flashMenu: some View {
        Menu {
            Picker("闪光灯", selection: $flash) {
                Text("自动").tag(AVCaptureDevice.FlashMode.auto).disabled(!supports(.auto))
                Text("开").tag(AVCaptureDevice.FlashMode.on).disabled(!supports(.on))
                Text("关").tag(AVCaptureDevice.FlashMode.off)
            }.pickerStyle(.inline)
        } label: {
            Image(systemName: flash == .off ? "bolt.slash" : flash == .on ? "bolt.fill" : "bolt.badge.automatic")
                .font(.system(size: 21)).frame(width: 48, height: 48)
                .background(.black.opacity(0.72), in: Circle())
        }.accessibilityLabel("闪光灯").accessibilityValue(flash == .auto ? "自动" : flash == .on ? "开" : "关")
            .disabled(!usable || (!supports(.auto) && !supports(.on))).cxID("assistant.camera.flash")
    }
    private func supports(_ mode: AVCaptureDevice.FlashMode) -> Bool { capability?.flash.contains(mode) == true }
    private func requestPermission() async {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            permissionPending = true
            _ = await AVCaptureDevice.requestAccess(for: .video)
            permissionPending = false
        }
        guard !Task.isCancelled else { return }
        start()
    }
    private func start() {
        guard !delivered, !album, !permissionPending, shot == nil, scene == .active else { return }
        stop()
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            problem = "相机权限受限。可以关闭相机或从相册选择。"
            return
        }
        problem = nil
        let current = ticket
        pipeline.start(front: front) { value in
            guard current == ticket, !delivered else { return }
            capability = value
            if value == nil { problem = "未找到可用镜头，请关闭相机或从相册选择。" }
            if !supports(flash) { flash = .off }
        }
    }
    private func takePhoto() {
        guard usable else { return }
        taking = true
        let current = ticket
        pipeline.shoot(flash) { bytes in
            guard current == ticket, !delivered else { return }
            stop()
            guard let bytes, UIImage(data: bytes) != nil else { problem = "拍摄失败，请重试。"; return }
            shot = bytes
        }
    }
    private func stop() {
        ticket = UUID()
        taking = false
        capability = nil
        pipeline.stop()
    }
    private func complete(_ sources: [AssistantAttachmentSource]) {
        guard !delivered else { return }
        delivered = true
        stop()
        finish(sources)
    }
}
