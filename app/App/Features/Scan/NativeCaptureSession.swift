import AVFoundation
import BakerNutrition
import ImageIO
import SwiftUI
import UIKit
import Vision

final class NativeCaptureSession: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = NativeCaptureSession()

    @Published private(set) var state: NativeCameraCaptureState = .permissionUnknown
    @Published private(set) var isRunning = false
    @Published private(set) var isCapturing = false
    @Published private(set) var detectedBarcode: GTIN?
    @Published private(set) var capturedImageURI: String?
    /// Whether the capture device has a controllable torch (front cameras and simulators do not).
    @Published private(set) var hasTorch = false
    @Published private(set) var isTorchOn = false
    /// Bars are reported only while the surface's mode reads them and nothing covers the camera.
    var readsBarcodes = false {
        didSet {
            readsBarcodesLock.withLock { _readsBarcodes = readsBarcodes }
            if !readsBarcodes, detectedBarcode != nil { detectedBarcode = nil }
        }
    }

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "dev.brandraft.baker.camera")
    private let visionQueue = DispatchQueue(label: "dev.brandraft.baker.camera.vision", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private let metadataOutput = AVCaptureMetadataOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let readsBarcodesLock = NSLock()
    private var _readsBarcodes = false
    /// Touched only on `visionQueue`.
    private var lastVisionScanTime: CFAbsoluteTime = 0
    /// Touched only on `sessionQueue`.
    private var configured = false
    private var currentInput: AVCaptureDeviceInput?
    private var configuredForBarcode = false
    /// The device behind the session input, kept on the main thread for the torch.
    private var captureDevice: AVCaptureDevice?
    private var stillHandler: ((Data?, SceneScale?) -> Void)?
    /// Main thread: a camera was opened and not closed since. A permission answer that arrives
    /// after the camera closed doesn't start it.
    private var wantsRunning = false
    /// Main thread: the system prompt is up, so a second open doesn't ask again.
    private var requestingAccess = false
    /// Main thread: the camera surfaces on screen. The session stops when the last one goes, so a
    /// surface closing never stops another's camera.
    private var holders: Set<UUID> = []

    /// The one preview layer, made once on the main thread and attached to the session before the
    /// session first starts (as Apple's AVCam does), so opening a camera never sets a preview's
    /// session while the session is starting.
    private(set) lazy var previewLayer: AVCaptureVideoPreviewLayer = {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        return layer
    }()

    /// At launch and on return to the foreground: configures the session ahead of the first open
    /// when the camera is already allowed. It never starts the session and never asks.
    func warmUp() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        _ = previewLayer
        sessionQueue.async { [weak self] in self?.configureIfNeeded() }
    }

    /// At the tap that opens the camera, in parallel with the cover's presentation.
    func open() {
        wantsRunning = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            start()
        case .notDetermined:
            guard !requestingAccess else { return }
            requestingAccess = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    self.requestingAccess = false
                    if granted {
                        if self.wantsRunning { self.start() }
                    } else {
                        self.publish(.permissionDenied)
                    }
                }
            }
        case .denied:
            publish(.permissionDenied)
        case .restricted:
            publish(.restricted)
        @unknown default:
            publish(.cameraUnavailable)
        }
    }

    /// A camera surface appeared: it holds the session open (and opens it if the tap didn't).
    func attach(_ holder: UUID) {
        holders.insert(holder)
        if !wantsRunning || !isRunning { open() }
    }

    /// A camera surface went: the session stops only when no other surface holds it.
    func detach(_ holder: UUID) {
        holders.remove(holder)
        if holders.isEmpty { close() }
    }

    /// Stops the session and the torch. The configuration stays for the next open.
    func close() {
        wantsRunning = false
        setTorch(on: false)
        if isCapturing { isCapturing = false }
        if state == .capturing { state = .cameraReady }
        if detectedBarcode != nil { detectedBarcode = nil }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            Task { @MainActor in self.publish(running: false) }
        }
    }

    func capturePhoto() {
        guard state == .cameraReady, !isCapturing else { return }
        isCapturing = true
        state = .capturing
        takeStill(includeDepth: true) { [weak self] data, scale in
            guard let self else { return }
            self.isCapturing = false
            guard let data, let uri = Self.writeCapturedPhoto(data, scale: scale) else {
                self.state = .failed
                return
            }
            self.state = .cameraReady
            self.capturedImageURI = uri
        }
    }

    /// A still for the label reader: it stays in memory and is never written or sent.
    @MainActor
    func captureStill() async -> UIImage? {
        await withCheckedContinuation { continuation in
            takeStill(includeDepth: false) { data, _ in continuation.resume(returning: data.flatMap(UIImage.init(data:))) }
        }
    }

    func clearCapturedImage() {
        capturedImageURI = nil
    }

    func fail() {
        isCapturing = false
        state = .failed
    }

    func toggleTorch() {
        setTorch(on: !isTorchOn)
    }

    /// Switches camera optics between Photo/Label mode (LiDAR 1x for metric meal depth) and
    /// Barcode mode (Triple/DualWide auto-macro + 1.5x comfortable QR-code framing distance).
    func setBarcodeMode(_ enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.configuredForBarcode = enabled
            guard self.configured else { return }
            self.applyDeviceForCurrentMode()
        }
    }

    private func takeStill(includeDepth: Bool, _ handler: @escaping (Data?, SceneScale?) -> Void) {
        guard stillHandler == nil else {
            handler(nil, nil)
            return
        }
        stillHandler = handler
        sessionQueue.async { [weak self, photoOutput] in
            guard let self else { return }
            guard self.session.isRunning else {
                Task { @MainActor in self.finishStill(nil, scale: nil) }
                return
            }
            let settings = AVCapturePhotoSettings()
            if includeDepth, photoOutput.isDepthDataDeliveryEnabled {
                settings.isDepthDataDeliveryEnabled = true
                settings.embedsDepthDataInPhoto = false
            }
            photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func finishStill(_ data: Data?, scale: SceneScale?) {
        let handler = stillHandler
        stillHandler = nil
        handler?(data, scale)
    }

    private func start() {
        _ = previewLayer
        sessionQueue.async { [weak self] in
            guard let self, self.configureIfNeeded() else { return }
            if !self.session.isRunning { self.session.startRunning() }
            let running = self.session.isRunning
            Task { @MainActor in
                // A close that came while the session was starting has queued its stop: don't
                // report the camera as running for a moment in between.
                guard self.wantsRunning else { return }
                self.publish(running: running)
                self.publish(running ? .cameraReady : .failed)
            }
        }
    }

    /// Publishes only real changes: every publish redraws the open camera.
    private func publish(_ next: NativeCameraCaptureState) {
        if state != next { state = next }
    }

    private func publish(running: Bool) {
        if isRunning != running { isRunning = running }
    }

    private func preferredDevice(barcodeMode: Bool) -> AVCaptureDevice? {
        if barcodeMode {
            // Triple / DualWide support automatic Ultra-Wide Macro when close AND 1.5x zoom for
            // comfortable QR-code scanning distance without blurring.
            return AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video)
        }
        // Prefer LiDAR (1x wide + absolute metric depth) and otherwise stay on the standard 1x
        // wide camera so non-LiDAR dual/triple virtual devices never open on the 0.5x ultra-wide.
        return AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video)
    }

    private func configureOptics(for device: AVCaptureDevice, barcodeMode: Bool) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isAutoFocusRangeRestrictionSupported {
                device.autoFocusRangeRestriction = barcodeMode ? .near : .none
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if barcodeMode {
                let wideZoom: CGFloat = device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 1.0
                let targetZoom = min(device.activeFormat.videoMaxZoomFactor, max(wideZoom, wideZoom * 1.5))
                device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, targetZoom)
            } else {
                let wideZoom: CGFloat = device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 1.0
                let targetZoom = device.deviceType == .builtInLiDARDepthCamera || device.deviceType == .builtInWideAngleCamera ? 1.0 : wideZoom
                device.videoZoomFactor = max(device.minAvailableVideoZoomFactor, min(device.activeFormat.videoMaxZoomFactor, targetZoom))
            }
        } catch {
            // Best-effort optics tuning; capture still works with default focus/zoom.
        }
    }

    private func configureMetadataTypes() {
        let wanted: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce, .code128]
        metadataOutput.metadataObjectTypes = wanted.filter { metadataOutput.availableMetadataObjectTypes.contains($0) }
    }

    private func applyDeviceForCurrentMode() {
        let barcodeMode = configuredForBarcode
        guard let device = preferredDevice(barcodeMode: barcodeMode) else { return }
        if currentInput?.device.uniqueID == device.uniqueID {
            configureOptics(for: device, barcodeMode: barcodeMode)
            return
        }
        guard let nextInput = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        photoOutput.isDepthDataDeliveryEnabled = false
        if let existing = currentInput { session.removeInput(existing) }
        if session.canAddInput(nextInput) {
            session.addInput(nextInput)
            currentInput = nextInput
        } else if let existing = currentInput, session.canAddInput(existing) {
            session.addInput(existing)
        }
        if !barcodeMode, photoOutput.isDepthDataDeliverySupported {
            photoOutput.isDepthDataDeliveryEnabled = true
        }
        if session.outputs.contains(metadataOutput) {
            configureMetadataTypes()
        }
        session.commitConfiguration()
        if let activeDevice = currentInput?.device {
            configureOptics(for: activeDevice, barcodeMode: barcodeMode)
            let torch = activeDevice.hasTorch && activeDevice.isTorchAvailable
            Task { @MainActor in
                self.captureDevice = activeDevice
                if self.hasTorch != torch { self.hasTorch = torch }
                if !torch, self.isTorchOn { self.isTorchOn = false }
            }
        }
    }

    /// Adds the best back camera for the active mode, the photo output, metadata barcode reader,
    /// and Vision video frame tap, once. Runs on `sessionQueue`.
    @discardableResult
    private func configureIfNeeded() -> Bool {
        if configured { return true }
        let barcodeMode = configuredForBarcode
        guard let device = preferredDevice(barcodeMode: barcodeMode) else {
            Task { @MainActor in self.publish(.cameraUnavailable) }
            return false
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            session.sessionPreset = .photo
            if session.canAddInput(input) {
                session.addInput(input)
                currentInput = input
            }
            if session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
                if !barcodeMode, photoOutput.isDepthDataDeliverySupported {
                    photoOutput.isDepthDataDeliveryEnabled = true
                }
            }
            if session.canAddOutput(metadataOutput) {
                session.addOutput(metadataOutput)
                metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
                configureMetadataTypes()
            }
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
                videoOutput.setSampleBufferDelegate(self, queue: visionQueue)
            }
            session.commitConfiguration()
            configureOptics(for: device, barcodeMode: barcodeMode)
            configured = true
            let torch = device.hasTorch && device.isTorchAvailable
            Task { @MainActor in
                self.captureDevice = device
                if self.hasTorch != torch { self.hasTorch = torch }
                if self.state == .permissionUnknown { self.state = .cameraReady }
            }
            return true
        } catch {
            Task { @MainActor in self.state = .failed }
            return false
        }
    }

    /// Locks the device to flip the torch. AVFoundation device access stays in this controller
    /// (app target); BakerCore stays UIKit-free.
    private func setTorch(on: Bool) {
        guard let device = captureDevice, device.hasTorch, device.isTorchAvailable else {
            if isTorchOn { isTorchOn = false }
            return
        }
        guard on != isTorchOn else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = on ? .on : .off
                device.unlockForConfiguration()
                Task { @MainActor in self.isTorchOn = on }
            } catch {
                Task { @MainActor in self.isTorchOn = false }
            }
        }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first,
              let payload = code.stringValue, let gtin = Self.gtin(payload, type: code.type) else { return }
        Task { @MainActor in
            if self.readsBarcodes, self.detectedBarcode != gtin { self.detectedBarcode = gtin }
        }
    }

    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let shouldRead = readsBarcodesLock.withLock { _readsBarcodes }
        guard shouldRead else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastVisionScanTime >= 0.2 else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastVisionScanTime = now

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.ean13, .ean8, .upce, .code128]
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right, options: [:])
        try? handler.perform([request])
        guard let observations = request.results,
              let gtin = observations.compactMap({ Self.gtin(from: $0) }).first else { return }
        Task { @MainActor in
            if self.readsBarcodes, self.detectedBarcode != gtin { self.detectedBarcode = gtin }
        }
    }

    /// Detects a prominent retail barcode (EAN-13, EAN-8, UPC-E, or valid-GTIN Code 128) in a
    /// captured or library photo so Photo mode can route barcode shots directly to barcode lookup.
    static func detectProminentGTIN(in imageURI: String) async -> GTIN? {
        await Task.detached(priority: .userInitiated) {
            guard let url = URL(string: imageURI), url.isFileURL,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            let rawOrientation = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation] as? UInt32
            let orientation = rawOrientation.flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.ean13, .ean8, .upce, .code128]
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            try? handler.perform([request])
            guard let observations = request.results else { return nil }
            let prominent = observations.compactMap { observation -> (GTIN, CGFloat)? in
                guard let gtin = Self.gtin(from: observation) else { return nil }
                let span = max(observation.boundingBox.width, observation.boundingBox.height)
                guard span >= 0.20 else { return nil }
                return (gtin, span)
            }
            return prominent.max(by: { $0.1 < $1.1 })?.0
        }.value
    }

    /// EAN-13 (UPC-A arrives as EAN-13 with a leading 0), EAN-8, UPC-E, and valid-GTIN Code 128.
    nonisolated static func gtin(_ payload: String, type: AVMetadataObject.ObjectType) -> GTIN? {
        switch type {
        case .ean13: GTIN(scanned: payload, symbology: payload.count == 12 ? .upcA : .ean13)
        case .ean8: GTIN(scanned: payload, symbology: .ean8)
        case .upce: GTIN(scanned: payload, symbology: .upcE)
        case .code128: GTIN(entered: payload)
        default: GTIN(entered: payload)
        }
    }

    nonisolated static func gtin(from observation: VNBarcodeObservation) -> GTIN? {
        guard let payload = observation.payloadStringValue else { return nil }
        switch observation.symbology {
        case .ean13: return GTIN(scanned: payload, symbology: payload.count == 12 ? .upcA : .ean13)
        case .ean8: return GTIN(scanned: payload, symbology: .ean8)
        case .upce: return GTIN(scanned: payload, symbology: .upcE)
        case .code128: return GTIN(entered: payload)
        default: return nil
        }
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let scale = error == nil ? Self.extractSceneScale(from: photo) : nil
        Task { @MainActor in self.finishStill(data, scale: scale) }
    }

    /// Reads center-region absolute depth (meters) + camera intrinsics to compute the physical
    /// width and height spanned by the captured photo. Returns nil when absolute depth is absent.
    private nonisolated static func extractSceneScale(from photo: AVCapturePhoto) -> SceneScale? {
        guard let rawDepth = photo.depthData,
              rawDepth.depthDataAccuracy == .absolute else { return nil }
        let depthData: AVDepthData
        if rawDepth.depthDataType == kCVPixelFormatType_DepthFloat32 {
            depthData = rawDepth
        } else if rawDepth.availableDepthDataTypes.contains(kCVPixelFormatType_DepthFloat32) {
            depthData = rawDepth.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        } else {
            return nil
        }
        guard let calibration = depthData.cameraCalibrationData else { return nil }

        let map = depthData.depthDataMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }

        let width = CVPixelBufferGetWidth(map)
        let height = CVPixelBufferGetHeight(map)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(map)
        guard width > 0, height > 0 else { return nil }

        let minX = Int(Double(width) * 0.35)
        let maxX = max(minX + 1, Int(Double(width) * 0.65))
        let minY = Int(Double(height) * 0.35)
        let maxY = max(minY + 1, Int(Double(height) * 0.65))
        let stepX = max(1, (maxX - minX) / 24)
        let stepY = max(1, (maxY - minY) / 24)
        let strideBytes = MemoryLayout<Float32>.stride

        var samples: [Double] = []
        samples.reserveCapacity(625)
        for y in stride(from: minY, to: maxY, by: stepY) {
            let rowOffset = y * bytesPerRow
            for x in stride(from: minX, to: maxX, by: stepX) {
                let value = Double(base.loadUnaligned(fromByteOffset: rowOffset + x * strideBytes, as: Float32.self))
                if value.isFinite, value > 0 {
                    samples.append(value)
                }
            }
        }

        let intrinsics = calibration.intrinsicMatrix
        let ref = calibration.intrinsicMatrixReferenceDimensions
        let orientation = (photo.metadata[kCGImagePropertyOrientation as String] as? NSNumber)?.uint32Value ?? 1
        return DepthScaleCalculator.sceneScale(
            centerDepthsMeters: samples,
            focalLengthX: Double(intrinsics.columns.0.x),
            focalLengthY: Double(intrinsics.columns.1.y),
            referenceWidth: Double(ref.width),
            referenceHeight: Double(ref.height),
            isRotated90: (5...8).contains(orientation)
        )
    }

    private nonisolated static func writeCapturedPhoto(_ data: Data, scale: SceneScale?) -> String? {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("BakerCaptures")
        let url = directory.appendingPathComponent("baker-capture-\(UUID().uuidString)").appendingPathExtension("jpg")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            if let scale {
                CapturedPhotoScaleStore.save(scale, for: url)
            }
            return url.absoluteString
        } catch {
            return nil
        }
    }
}

/// The camera's own colours: the dark tokens in either theme.
struct NativeCameraPreview: UIViewRepresentable {
    let preview: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> NativeCameraPreviewView {
        let view = NativeCameraPreviewView()
        view.backgroundColor = .black
        view.host(preview)
        return view
    }

    func updateUIView(_ uiView: NativeCameraPreviewView, context: Context) {
        uiView.host(preview)
    }
}

final class NativeCameraPreviewView: UIView {
    private weak var preview: AVCaptureVideoPreviewLayer?

    func host(_ layer: AVCaptureVideoPreviewLayer) {
        guard layer.superlayer !== self.layer else { return }
        layer.removeFromSuperlayer()
        self.layer.addSublayer(layer)
        preview = layer
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview?.frame = bounds
        CATransaction.commit()
    }
}

extension NativeCameraCaptureProofState {
    static func from(_ state: DevRouteState) -> Self? {
        switch state {
        case .loading:
            return .preparing
        case .permissionDenied:
            return .permissionDenied
        case .cameraUnavailable:
            return .cameraUnavailable
        case .cameraReady:
            return .cameraReady
        case .capturing:
            return .capturing
        case .cameraFailed:
            return .failed
        default:
            return nil
        }
    }

}

