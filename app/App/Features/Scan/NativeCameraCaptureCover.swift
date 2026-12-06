import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import BakerFoodFacts
import BakerNutrition

// The one capture surface (prototype `camera`, `barcode`, `label`): one full-screen cover over one
// capture session, with Photo, Barcode and Label as modes that change in place, as in the system
// Camera. The strip under the viewfinder slides so the active mode sits over the shutter; a tap on
// a word or a sideways swipe on the viewfinder changes it. The session keeps running across modes.

enum NativeCameraCaptureProofState {
    case preparing
    case permissionDenied
    case cameraUnavailable
    case cameraReady
    case capturing
    case failed
}

enum NativeCameraCaptureState: Equatable {
    case permissionUnknown
    case permissionDenied
    case restricted
    case cameraUnavailable
    case cameraReady
    case capturing
    case failed
}

/// What the DEBUG routes draw instead of the live camera, which the simulator lacks: the plate,
/// a packet whose bars are read, a nutrition label, and the stage the route starts at.
struct NativeCaptureFixture {
    static var logPhoto: Self? {
        NativeScannerFixture.isActive && CommandLine.arguments.contains("-logPhotoFixture") ? Self() : nil
    }

    /// The Log photo fixture opens at a known time so a save that uses the wall clock is detectable.
    static var logOpenedAt: Date? {
        #if DEBUG
        if logPhoto != nil {
            return Calendar.current.date(bySettingHour: 8, minute: 37, second: 42, of: SwiftUIDevFixtures.referenceDate)
        }
        #endif
        return nil
    }

    var proofState: NativeCameraCaptureProofState = .cameraReady
    /// Photo shows the packet and reads its bars at once (`FoodCameraDetected`).
    var photoDetects = false
    var waitsForBarcode = false
    /// The packet's number in Barcode mode.
    var barcodeCode = FoodFactsDevFixtures.foundCode
    /// The label card's lines; empty reads as unreadable.
    var labelLines = FoodFactsDevFixtures.usLabelLines
    var stage: FoodSearchStage?

    /// A camera DEBUG route's fixture: `-state permission-denied` is the denied camera, `-state
    /// error` an unreadable label and an offline lookup.
    static func route(stage: FoodSearchStage) -> Self? {
        guard stage.captureMode != nil else { return nil }
        var fixture = Self(stage: stage)
        fixture.waitsForBarcode = NativeScannerFixture.isActive && CommandLine.arguments.contains("-proofWaitingBarcode")
        switch NativeScannerFixture.state {
        case "permission-denied": fixture.proofState = .permissionDenied
        case "error": fixture.labelLines = []
        default: break
        }
        fixture.photoDetects = stage == .cameraDetected
        if stage == .barcodeNotFound { fixture.barcodeCode = FoodFactsDevFixtures.notFoundCode }
        return fixture
    }
}

struct NativeCaptureSurface: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.barcodeLookup) private var service
    @Environment(\.openURL) private var openURL
    @ObservedObject private var camera = NativeCaptureSession.shared
    @State private var state: CaptureSurfaceState
    @State private var frozenPhoto: String?
    @State private var fixtureTorch = false
    @State private var pendingShot = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedPhotoRequestID: String?
    @State private var isPhotoPickerPresented = false
    @State private var appliedStage = false
    // Barcode
    @State private var lookup: BarcodeLookupModel?
    @State private var typedLookup = false
    private var showingPad: Bool { sheet?.id == "number" }
    @State private var errorShakes = 0
    @State private var padNudges = 0
    /// A code whose answer the user closed: the camera, still on the packet, doesn't reopen it.
    @State private var dismissedCode: GTIN?
    @State private var sheet: CaptureSheet?
    @State private var afterSheet: (() -> Void)?
    // Label
    @State private var label = NativeLabelReadState()
    /// This surface's hold on the shared session.
    @State private var surfaceID = UUID()

    let entry: CaptureEntry
    let l10n: BakerLocalization
    let formatter: NutritionFormatter
    /// The app's appearance. The camera stays dark; the found card, the number panel and the
    /// sheets follow the app, as in the prototype.
    let contentColorScheme: ColorScheme
    let provider: PhotoAnalysisProvider?
    let changeProvider: (() -> Void)?
    let fixture: NativeCaptureFixture?
    let onCancel: () -> Void
    let onManualEntry: () -> Void
    let onCapturedImage: (String) -> Void
    let onFood: (Food, Double?) -> Void
    /// The custom food form's reading: Label returns its values there instead of opening New food.
    let onLabelReading: ((NutritionLabelReading) -> Void)?

    init(entry: CaptureEntry, canReadPackets: Bool, l10n: BakerLocalization, formatter: NutritionFormatter = NutritionFormatter(),
         contentColorScheme: ColorScheme, provider: PhotoAnalysisProvider? = nil, changeProvider: (() -> Void)? = nil,
         fixture: NativeCaptureFixture? = nil, onCancel: @escaping () -> Void, onManualEntry: @escaping () -> Void = {},
         onCapturedImage: @escaping (String) -> Void = { _ in }, onFood: @escaping (Food, Double?) -> Void = { _, _ in },
         onLabelReading: ((NutritionLabelReading) -> Void)? = nil) {
        var initial = CaptureSurfaceState(entry: entry, canReadPackets: canReadPackets)
        if let mode = fixture?.stage?.captureMode { initial.select(mode) }
        _state = State(initialValue: initial)
        let numberEntry = fixture?.stage == .barcode || fixture?.stage == .typeNumber
        _sheet = State(initialValue: fixture?.proofState == .cameraReady && numberEntry ? .number : nil)
        self.entry = entry
        self.l10n = l10n
        self.formatter = formatter
        self.contentColorScheme = contentColorScheme
        self.provider = provider
        self.changeProvider = changeProvider
        self.fixture = fixture
        self.onCancel = onCancel
        self.onManualEntry = onManualEntry
        self.onCapturedImage = onCapturedImage
        self.onFood = onFood
        self.onLabelReading = onLabelReading
    }

    private var mode: CaptureMode { state.mode }
    private var modeAnimation: Animation { BakerMotion.resolved(BakerMotion.navigation, reduceMotion: reduceMotion) }

    private var presentedState: NativeCameraCaptureState {
        guard let proofState = fixture?.proofState else { return camera.state }
        switch proofState {
        case .preparing: return .permissionUnknown
        case .permissionDenied: return .permissionDenied
        case .cameraUnavailable: return .cameraUnavailable
        case .cameraReady: return .cameraReady
        case .capturing: return .capturing
        case .failed: return .failed
        }
    }

    /// The viewfinder is up (or still starting): no panel over it.
    private var showsViewfinder: Bool { presentedState.isReadyLike || presentedState == .permissionUnknown }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                VStack(spacing: 8) {
                    topRow
                    if showsViewfinder {
                        GeometryReader { field in
                            let side = min(proxy.size.width * 7 / 9, field.size.height)
                            let size = CGSize(width: side, height: side)
                            ZStack {
                                viewfinder(size)
                                modeLayer(size)
                            }
                            .frame(width: side, height: side)
                            .clipped()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        controls
                    } else {
                        BakerCenterField {
                            VStack(spacing: 16) {
                                permissionStatePanel
                                recoveryControls
                            }
                            .padding(16)
                            .bakerGroupCard()
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
                if let frozenPhoto {
                    NativeScanEvidenceImage(imageURI: frozenPhoto)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped().accessibilityHidden(true)
                }
            }
        }
        .foregroundStyle(BakerColors.coverDark.ink.color)
        .background(BakerColors.coverDark.paper.color.ignoresSafeArea())
        // A sideways swipe anywhere on the cover, the strip and the controls included, changes the
        // mode; taps still reach the buttons, and a downward swipe still closes.
        .background(NativeModeSwipeArea(enabled: swipeEnabled, onSwipe: modeSwiped).accessibilityHidden(true))
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-camera-capture-cover")
        .photosPicker(isPresented: $isPhotoPickerPresented, selection: photoSelection, matching: .images)
        .sheet(item: $sheet, onDismiss: sheetDismissed) { sheet in
            sheetContent(sheet)
                // A cover or sheet doesn't inherit a dev text size override; on a phone this is the system size.
                .dynamicTypeSize(dynamicTypeSize)
                .environment(\.colorScheme, contentColorScheme)
                .preferredColorScheme(contentColorScheme)
        }
        .bakerDraftGuard(isDirty: false, isBusy: lookup?.isLooking ?? false)
        .onAppear {
            // The tap that opened the camera has usually started the session already; this
            // covers any other way in.
            if fixture == nil {
                camera.setBarcodeMode(mode == .barcode)
                camera.attach(surfaceID)
            }
            camera.readsBarcodes = readsBarcodes
        }
        .task {
            if lookup == nil, let service { lookup = BarcodeLookupModel(service: service) }
            await applyStage()
        }
        .task(id: fixtureScanKey) { await fixtureScan() }
        .task(id: selectedPhotoRequestID) { await loadSelectedPhoto() }
        .onChange(of: frozenPhoto) { _, photo in if let photo { onCapturedImage(photo) } }
        .onChange(of: mode) { _, next in
            if fixture == nil { camera.setBarcodeMode(next == .barcode) }
        }
        .onChange(of: camera.capturedImageURI) { _, imageURI in
            guard let imageURI, mode == .photo else { return }
            camera.clearCapturedImage()
            Task { @MainActor in
                await routeCapturedPhoto(imageURI)
            }
        }
        .onChange(of: camera.detectedBarcode) { _, code in
            if let code { scanned(code) }
        }
        .onChange(of: camera.isRunning) { _, running in
            if running, pendingShot {
                pendingShot = false
                capture()
            }
        }
        .onChange(of: lookup?.state) { _, state in
            if let state { react(to: state) }
        }
        .onChange(of: readsBarcodes) { _, reads in camera.readsBarcodes = reads }
        .onDisappear {
            label.cancel()
            // Stops the session only when no other camera surface still holds it.
            if fixture == nil { camera.detach(surfaceID) }
        }
    }

    // MARK: Viewfinder

    @ViewBuilder
    private func viewfinder(_ size: CGSize) -> some View {
        if let fixture {
            // Offline routes never start a capture session or a remote image request.
            if fixture.proofState == .cameraReady || fixture.proofState == .capturing {
                fixtureFrame(fixture, size: size)
            } else {
                BakerColors.coverDark.paper.color
            }
        } else if showsViewfinder {
            // The preview layer sits on the session from the first frame: dark until the first
            // video frame arrives, never a "preparing" panel.
            NativeCameraPreview(preview: camera.previewLayer)
        } else {
            BakerColors.coverDark.paper.color
        }
    }

    @ViewBuilder
    private func fixtureFrame(_ fixture: NativeCaptureFixture, size: CGSize) -> some View {
        switch mode {
        case .photo:
            if fixture.photoDetects {
                NativeBarcodeFixtureFrame(code: fixture.barcodeCode)
            } else {
                Image("ChickenKabsaFixture").resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .accessibilityHidden(true)
            }
        case .barcode:
            NativeBarcodeFixtureFrame(code: fixture.barcodeCode)
        case .label:
            NativeCoverGround()
        }
    }

    /// What sits between the viewfinder and the controls: the plate guide, the barcode reticle or
    /// the label and its reticle. It changes with the mode; under Reduce Motion it cross-fades.
    private func modeLayer(_ size: CGSize) -> some View {
        ZStack {
            if state.modes.contains(.photo) {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(BakerColors.coverDark.ruleStrong.color, lineWidth: 1)
                    .modeLayer(.photo, active: mode, reduceMotion: reduceMotion, marked: fixture != nil)
            }
            if state.modes.contains(.barcode) {
                NativeBarcodeReticleLayer(locked: barcodeLocked, size: size)
                    .modeLayer(.barcode, active: mode, reduceMotion: reduceMotion, marked: fixture != nil)
            }
            if state.modes.contains(.label) || mode == .label {
                NativeLabelModeLayer(read: label, size: size)
                    .modeLayer(.label, active: mode, reduceMotion: reduceMotion, marked: fixture != nil)
            }
        }.allowsHitTesting(false)
    }

    // MARK: Modes

    /// A sideways swipe anywhere on the viewfinder changes the mode, as in the system Camera.
    /// The swipe is live only when there is another mode to go to and nothing covers the camera.
    private var swipeEnabled: Bool {
        state.modes.count > 1 && frozenPhoto == nil && !showingPad && sheet == nil && !label.isReading
    }

    private func modeSwiped(_ translation: CGSize) {
        guard frozenPhoto == nil, !showingPad, sheet == nil,
              let target = state.swipeTarget(dx: translation.width, dy: translation.height) else { return }
        switchMode(to: target)
    }

    private func switchMode(to next: CaptureMode) {
        guard next != mode, !label.isReading else { return }
        var updated = state
        guard updated.select(next) else { return }
        BakerHaptic.selection.fire()
        leave(mode)
        withAnimation(modeAnimation) { state = updated }
        UIAccessibility.post(notification: .announcement, argument: l10n.text(next.titleKey))
    }

    /// What a mode leaves behind when another takes over: its card, keypad or reading.
    private func leave(_ old: CaptureMode) {
        pendingShot = false
        dismissedCode = nil
        if old == .label { label.reset() } else { lookup?.reset() }
    }

    private var readsBarcodes: Bool {
        mode.readsBarcodes && sheet == nil && !showingPad && frozenPhoto == nil && service != nil
    }

    private var fixtureScanKey: String { "\(mode.rawValue)-\(readsBarcodes)-\(lookup?.state == .idle)" }

    /// The fixture packet is "read" as the live camera would read it: Photo at once
    /// (`FoodCameraDetected`), Barcode once the reticle has framed it (the prototype's 1.1 s).
    private func fixtureScan() async {
        guard let fixture, !fixture.waitsForBarcode, fixture.proofState == .cameraReady, readsBarcodes, lookup?.state == .idle,
              mode == .barcode || fixture.photoDetects, let code = GTIN(entered: fixture.barcodeCode) else { return }
        // Typed routes look their number up from the keypad; their packet is only scenery.
        if mode == .barcode, fixture.stage?.opensKeypad == true, !appliedStage || typedLookup { return }
        let delay = NativeScannerFixture.state == "delayed-scan" ? 3000 : mode == .barcode ? 1100 : 0
        try? await Task.sleep(for: .milliseconds(delay))
        guard !Task.isCancelled, readsBarcodes else { return }
        scanned(code)
    }

    private func scanned(_ gtin: GTIN) {
        // A different packet ends the hold on the one whose answer was closed.
        if let dismissedCode, dismissedCode != gtin { self.dismissedCode = nil }
        guard let lookup, readsBarcodes, !lookup.isLooking, lookup.gtin != gtin, gtin != dismissedCode else { return }
        if mode == .barcode { BakerHaptic.medium.fire() }
        typedLookup = false
        Task { await lookup.scanned(gtin) }
    }

    private func lookUpTyped() {
        guard let lookup else { return }
        guard lookup.canLookUp else {
            padNudges += 1
            return
        }
        BakerHaptic.light.fire()
        typedLookup = true
        dismissedCode = nil
        Task { await lookup.submitEntry() }
    }

    /// Locked, the reticle moves onto the bars, as the prototype's does.
    private var barcodeLocked: Bool {
        switch lookup?.screen {
        case .looking?, .found?, .saved?, .incomplete?: true
        default: false
        }
    }

    private func react(to lookupState: BarcodeLookupModel.State) {
        switch CaptureBarcodeReaction.reaction(to: lookupState, typed: typedLookup, mode: mode) {
        case .none, .showCard:
            break
        case .logSaved(let food):
            onFood(food, nil)
        case .openFound(let product):
            open(.found(product))
        case let .openMissing(gtin, result):
            open(.missing(gtin, result))
        case .shake:
            if showingPad { sheet = nil }
            errorShakes += 1
        }
    }

    /// The found card, or the photo card's Add.
    private func cardTapped() {
        guard let lookup, case let .result(gtin, result) = lookup.state else { return }
        switch CaptureBarcodeReaction.cardAction(gtin, result) {
        case .logSaved(let food): onFood(food, nil)
        case .openFound(let product): open(.found(product))
        case let .openMissing(gtin, result): open(.missing(gtin, result))
        case .none, .showCard, .shake: break
        }
    }

    // MARK: Sheets over the camera (`barcode-found`, `barcode-missing`, New food)

    private enum CaptureSheet: Identifiable {
        case found(FoodFactsProduct)
        case missing(GTIN, BarcodeLookupResult)
        case number
        case newFood(CustomFoodDraft)

        var id: String {
            switch self {
            case .found(let product): "found-\(product.gtin.value)"
            case .missing(let gtin, _): "missing-\(gtin.value)"
            case .number: "number"
            case .newFood: "new-food"
            }
        }
    }

    private func open(_ next: CaptureSheet) {
        if showingPad { then { sheet = next } } else { sheet = next }
    }

    /// Runs `next` once the open sheet has gone, so two presentations never race.
    private func then(_ next: @escaping () -> Void) {
        if sheet == nil {
            next()
        } else {
            afterSheet = next
            sheet = nil
        }
    }

    private func sheetDismissed() {
        let next = afterSheet
        afterSheet = nil
        if next == nil {
            // Closed by hand. A typed answer or a missing product clears, and the packet still in
            // front of the camera doesn't reopen it; a finished label can be read again.
            if mode == .barcode, let lookup, case .result = lookup.state, typedLookup || lookup.screen == .missing {
                dismissedCode = lookup.gtin
                lookup.reset()
            }
            if mode == .label, case .result = label.phase { label.reset() }
        }
        next?()
    }

    @ViewBuilder
    private func sheetContent(_ sheet: CaptureSheet) -> some View {
        switch sheet {
        case .number:
            if let lookup {
                NavigationStack {
                    NativeBarcodeNumberPanel(model: lookup, l10n: l10n, contentColorScheme: contentColorScheme, nudges: padNudges, onLookUp: lookUpTyped)
                        .navigationTitle(l10n.text("camera.barcodeMode"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(l10n.text("camera.cancel")) { self.sheet = nil }
                                    .disabled(lookup.isLooking)
                                    .accessibilityIdentifier("native-barcode-keypad-cancel")
                            }
                        }
                }
                .interactiveDismissDisabled(lookup.isLooking)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        case .found(let product):
            NativeFoodFactsConfirmView(
                product: product, l10n: l10n, formatter: formatter,
                save: { try await save(product) },
                onFood: { food, grams in
                    self.sheet = nil
                    onFood(food, grams)
                },
                onScanLabel: { readLabel(CustomFoodDraft(product: product)) },
                onClose: { self.sheet = nil }
            )
            .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.76), .large])
        case let .missing(gtin, result):
            NativeBarcodeMissingView(
                gtin: gtin, result: result, l10n: l10n,
                onClose: { self.sheet = nil },
                onScanLabel: { draft in readLabel(draft) },
                onTypeValues: { draft in then { self.sheet = .newFood(draft) } },
                onRetry: {
                    // After the sheet has gone, so its dismissal can't reset the new answer.
                    then { Task { await lookup?.lookup(gtin) } }
                }
            )
            .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.fraction(0.62), .large])
        case .newFood(let draft):
            NavigationStack {
                NativeCustomFoodForm(draft: draft, title: l10n.text("log.newFood"), l10n: l10n,
                                     save: { try await save($0) },
                                     onFood: { food in
                                         self.sheet = nil
                                         onFood(food, nil)
                                     },
                                     onScanLabel: { draft in readLabel(draft) },
                                     onClose: { self.sheet = nil })
            }
            .presentationDetents([.large])
        }
    }

    private func save(_ product: FoodFactsProduct) async throws -> Food {
        guard let service else { throw CancellationError() }
        return try await service.save(product)
    }

    private func save(_ draft: CustomFoodDraft) async throws -> Food {
        guard let service else { throw CancellationError() }
        return try await service.save(draft)
    }

    /// "Scan the label" and "Read the label instead": the sheet closes and this camera turns to
    /// Label in place, carrying the barcode or the product.
    /// The mode changes at once, under the sheet as it goes down: a mode switch isn't a
    /// presentation, so it needn't wait for the dismissal.
    private func readLabel(_ draft: CustomFoodDraft) {
        var updated = state
        guard updated.readLabel(startingFrom: draft) else { return }
        if mode != .label {
            BakerHaptic.selection.fire()
            leave(mode)
        } else {
            // New food's "Scan label" after a read: aim again for a fresh one.
            label.reset()
        }
        withAnimation(modeAnimation) { state = updated }
        UIAccessibility.post(notification: .announcement, argument: l10n.text(CaptureMode.label.titleKey))
        // Closes the sheet as a hand-off, so its dismissal doesn't reset the new mode.
        then {}
    }

    // MARK: Label

    private var labelReady: Bool {
        if let fixture { return fixture.proofState == .cameraReady }
        return showsViewfinder
    }

    private func shootLabel() {
        guard labelReady, !label.isReading, label.phase.acceptsShutter else { return }
        BakerHaptic.medium.fire()
        if let lines = fixture?.labelLines {
            label.read(lines: lines)
        } else {
            let camera = camera
            label.read { await camera.captureStill() }
        }
    }

    private func useLabel(_ reading: NutritionLabelReading) {
        BakerHaptic.light.fire()
        if let onLabelReading {
            onLabelReading(reading)
        } else {
            sheet = .newFood(state.draft(applying: reading))
        }
    }

    // MARK: Permission panel

    private var permissionStatePanel: some View {
        VStack(spacing: 8) {
            Image(systemName: presentedState.requiresSettingsAction ? "camera.badge.ellipsis" : "camera")
                .font(.largeTitle)
                .accessibilityHidden(true)
            Text(permissionTitle).bakerType(BakerType.large).accessibilityAddTraits(.isHeader)
            Text(permissionMessage).bakerType(BakerType.body)
                .foregroundStyle(NativeCameraInk.secondary)
        }
        .multilineTextAlignment(.center)
        .accessibilityIdentifier("native-camera-permission-state")
    }

    private var recoveryControls: some View {
        VStack(spacing: 6) {
            if state.modes.count > 1 { modes }
            if presentedState.requiresSettingsAction {
                BakerPrimaryButton(l10n.text("scan.openSettings"), action: openAppSettings)
                    .accessibilityIdentifier("native-camera-open-settings-button")
            }
            if canRetryCamera {
                BakerPrimaryButton(l10n.text("scan.tryCameraAgain")) { camera.open() }
                    .accessibilityIdentifier("native-camera-retry-button")
            }
            let secondary = presentedState.requiresSettingsAction || canRetryCamera
            if mode.showsLibrary {
                Group {
                    if secondary {
                        BakerOutlineButton(l10n.text("feScan.choosePhoto")) { isPhotoPickerPresented = true }
                    } else {
                        BakerPrimaryButton(l10n.text("feScan.choosePhoto")) { isPhotoPickerPresented = true }
                    }
                }
                .accessibilityIdentifier("native-camera-library-button")
            }
            if mode == .barcode {
                modeStatus
                shutterSlot
            } else if mode == .photo {
                BakerOutlineButton(l10n.text("feScan.manual"), action: manualEntry)
                .accessibilityIdentifier("native-camera-manual-button")
            } else {
                modeStatus
                BakerOutlineButton(l10n.text(entry == .foodForm ? "s5.typeItIn" : "feScan.createFood")) {
                    if entry == .foodForm { onCancel() } else { open(.newFood(state.labelDraft)) }
                }
                .accessibilityIdentifier("native-camera-label-fallback")
            }
        }
    }

    private var permissionTitle: String {
        switch presentedState {
        case .permissionDenied, .restricted:
            return l10n.text("feScan.cameraOff")
        case .cameraUnavailable:
            return l10n.text("scan.cameraUnavailableTitle")
        case .failed:
            return l10n.text("scan.cameraFailedTitle")
        case .permissionUnknown, .cameraReady, .capturing:
            return l10n.text("scan.cameraTitle")
        }
    }

    /// What still works in this mode: a library photo or search for a meal, the number under the
    /// bars for a packet, a library photo or typed values for a label.
    private var permissionMessage: String {
        switch presentedState {
        case .permissionDenied, .restricted:
            switch mode {
            case .photo: return l10n.text("scan.cameraPermissionDeniedMessage")
            case .barcode: return l10n.text("barcode.cameraDenied")
            case .label: return l10n.text("s5.labelDenied")
            }
        case .cameraUnavailable:
            switch mode {
            case .photo: return l10n.text("scan.cameraUnavailableMessage")
            case .barcode: return l10n.text("barcode.scannerUnavailable")
            case .label: return l10n.text("s5.labelUnavailable")
            }
        case .failed:
            return l10n.text("scan.cameraRetryMessage")
        case .permissionUnknown, .cameraReady, .capturing:
            return l10n.text("scan.cameraSubtitle")
        }
    }

    private var canCapture: Bool {
        presentedState == .cameraReady || presentedState == .permissionUnknown && fixture == nil
    }

    private var isCapturing: Bool {
        presentedState == .capturing || camera.isCapturing
    }

    private var canRetryCamera: Bool {
        guard fixture == nil else {
            return false
        }

        if case .failed = presentedState {
            return true
        }

        return false
    }

    private var photoSelection: Binding<PhotosPickerItem?> {
        Binding(
            get: { selectedPhotoItem },
            set: { item in
                selectedPhotoItem = item
                selectedPhotoRequestID = item.map { _ in UUID().uuidString }
            }
        )
    }

    // MARK: Photo

    private func capture() {
        guard canCapture, !isCapturing else {
            return
        }

        if fixture != nil {
            BakerHaptic.medium.fire()
            frozenPhoto = ScanDevFixtures.photoURI
            return
        }
        guard camera.isRunning else {
            // The session is still starting from the tap that opened the camera: the photo is
            // taken the moment it runs.
            pendingShot = true
            return
        }
        BakerHaptic.medium.fire()
        camera.capturePhoto()
    }

    @MainActor
    private func loadSelectedPhoto() async {
        guard let requestID = selectedPhotoRequestID, let selectedPhotoItem else {
            return
        }
        let data = try? await selectedPhotoItem.loadTransferable(type: Data.self)
        guard selectedPhotoRequestID == requestID else {
            return
        }
        clearSelectedPhoto()
        if mode == .label {
            // A label photo from the library is read here, as the shutter's still is.
            label.read(image: data.flatMap { UIImage(data: $0) }, fromLibrary: true)
            return
        }
        guard let data, let imageURI = writeSelectedPhoto(data) else {
            camera.fail()
            return
        }
        await routeCapturedPhoto(imageURI)
    }

    /// Checks a captured or library photo for a prominent retail barcode before sending it to
    /// meal analysis; if found, routes straight into barcode lookup instead of failing as NOT_FOOD.
    @MainActor
    private func routeCapturedPhoto(_ imageURI: String) async {
        if service != nil, let lookup, let gtin = await NativeCaptureSession.detectProminentGTIN(in: imageURI) {
            if let url = URL(string: imageURI), url.isFileURL {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: CapturedPhotoScaleStore.sidecarURL(for: url))
            }
            BakerHaptic.medium.fire()
            dismissedCode = nil
            typedLookup = true
            if state.modes.contains(.barcode) { _ = state.select(.barcode) }
            await lookup.scanned(gtin)
            return
        }
        camera.detach(surfaceID)
        frozenPhoto = imageURI
    }

    private func clearSelectedPhoto() {
        selectedPhotoItem = nil
        selectedPhotoRequestID = nil
    }

    private func writeSelectedPhoto(_ data: Data) -> String? {
        guard let image = UIImage(data: data),
              let jpegData = image.jpegData(compressionQuality: 0.92) else {
            return nil
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("baker-library-\(UUID().uuidString)")
            .appendingPathExtension("jpg")
        do {
            try jpegData.write(to: url, options: .atomic)
            return url.absoluteString
        } catch {
            return nil
        }
    }

    private func cancel() {
        BakerHaptic.light.fire()
        camera.detach(surfaceID)
        onCancel()
    }

    private func manualEntry() {
        camera.detach(surfaceID)
        onManualEntry()
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            return
        }
        openURL(url)
    }

    // MARK: DEBUG stages

    /// Typed routes: the keypad holds the fixture number, or it is looked up at once.
    @MainActor
    private func applyStage() async {
        guard !appliedStage else { return }
        appliedStage = true
        guard let stage = fixture?.stage, let lookup, fixture?.proofState == .cameraReady else { return }
        switch stage {
        case .barcode:
            lookup.entry = FoodFactsDevFixtures.foundCode
        case .barcodeFound, .barcodeNotFound:
            // `-state error`: the network refuses the fixture's number, as offline.
            lookup.entry = NativeScannerFixture.state == "error" ? FoodFactsDevFixtures.offlineCode
                : stage == .barcodeFound ? FoodFactsDevFixtures.foundCode : FoodFactsDevFixtures.notFoundCode
            typedLookup = true
            await lookup.submitEntry()
        default:
            break
        }
    }

    // MARK: Chrome

    /// Close, the mode's sign (the photo provider, or "On this iPhone" for a label), the torch.
    private var topRow: some View {
        HStack(spacing: 8) {
            NativeCameraGlassButton(systemImage: "xmark", label: l10n.text("camera.close"), action: cancel)
                .accessibilityIdentifier("native-camera-close-button")
            Spacer(minLength: 0)
            ZStack {
                if showsViewfinder, mode.showsProvider, let provider {
                    Group {
                        if let changeProvider {
                            Button { BakerHaptic.selection.fire(); changeProvider() } label: { privacyPill(provider, changeable: true) }
                                .buttonStyle(BakerPressStyle())
                        } else {
                            privacyPill(provider, changeable: false)
                        }
                    }
                    .transition(.opacity)
                } else if mode == .label {
                    // Capped like BakerOutbound in the same bar, so it holds one line at AX sizes (52).
                    Text(l10n.text("feScan.nutritionLabel")).bakerType(BakerType.navigation)
                        .lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityShowsLargeContentViewer()
                        .accessibilityIdentifier("native-label-on-phone")
                }
            }
            Spacer(minLength: 0)
            torchButton
        }
        .padding(.horizontal, 16)
        .animation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion), value: mode)
    }

    /// The torch shows when the device has one; the offline viewfinder shows it so the
    /// screen reads as the camera does.
    @ViewBuilder
    private var torchButton: some View {
        let live = fixture == nil && camera.hasTorch && presentedState.isReadyLike
        let shown = fixture?.proofState == .cameraReady
        if live || shown {
            let on = live ? camera.isTorchOn : fixtureTorch
            NativeCameraGlassButton(systemImage: on ? "bolt.fill" : "bolt.slash", label: l10n.text(on ? "camera.flashOn" : "camera.flashOff"),
                                    highlighted: on) {
                BakerHaptic.selection.fire()
                if live { camera.toggleTorch() } else { fixtureTorch.toggle() }
            }
            .accessibilityIdentifier("native-camera-torch-button")
        } else {
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
        }
    }

    /// Cloud Scan when the photo would leave the phone; the phone mark when it is read here.
    /// Never a provider's logo: that belongs to the provider's name, not to a privacy sign.
    private func privacyPill(_ provider: PhotoAnalysisProvider, changeable: Bool) -> some View {
        let flagged = provider == .cloud
        let label = l10n.text(flagged ? "camera.cloudPrivacy" : "camera.localPrivacy")
        return Group {
            if flagged {
                BakerOutbound(name: l10n.text(provider.privacyTitleKey), onDark: true)
            } else {
                Text(l10n.text(provider.privacyTitleKey)).bakerType(BakerType.metadata)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(changeable ? label + " " + l10n.text("camera.tapToChange") : label)
        .accessibilityShowsLargeContentViewer {
            if provider == .apple { Label(label, systemImage: "iphone") } else { Text(label) }
        }
        .accessibilityIdentifier("native-camera-provider")
    }

    private var controls: some View {
        VStack(spacing: 18) {
            modeStatus
                .frame(maxWidth: .infinity)
            // The strip and the shutter row keep their full height at every text size; the viewfinder
            // and the status card above give way.
            if state.modes.count > 1 && state.modes.contains(mode) {
                modes.fixedSize(horizontal: false, vertical: true)
            }
            if mode == .photo, provider == nil {
                Text(l10n.text("camera.photoUnavailable")).bakerType(BakerType.foot)
                    .foregroundStyle(NativeCameraInk.primary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, BakerSpacing.screen)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // A fixed-height row, so the strip and the status above it never jump between modes.
            HStack(spacing: 0) {
                if mode == .barcode {
                    // Barcode has no shutter: the row holds one full-width Type the number.
                    shutterSlot
                } else {
                    ZStack {
                        if mode.showsLibrary { libraryPicker }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    shutterSlot
                    ZStack {
                        if mode.showsSearch { manualEntryButton }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, mode == .barcode ? 20 : 34)
            .frame(minHeight: 80) // 80 at every size but AX barcode, whose two-line capsule needs more
            .fixedSize(horizontal: false, vertical: true)
            .animation(BakerMotion.resolved(BakerMotion.reveal, reduceMotion: reduceMotion), value: mode)
        }
    }

    /// The card, row or tray a mode shows above the strip.
    @ViewBuilder
    private var modeStatus: some View {
        switch mode {
        case .photo:
            if let lookup, presentedState.isReadyLike, sheet == nil, lookup.state != .idle, lookup.state != .invalidCode {
                ScrollView(showsIndicators: false) {
                    NativePhotoBarcodeCard(model: lookup, l10n: l10n, formatter: formatter, onAdd: cardTapped)
                        .padding(.horizontal, BakerSpacing.screen)
                }
                // Its own height up to the cap, then it scrolls; the viewfinder takes what is left.
                .frame(maxHeight: dynamicTypeSize.isAccessibilitySize ? 200 : 300)
                .fixedSize(horizontal: false, vertical: true)
                .transition(BakerMotion.resolvedTransition(.move(edge: .bottom).combined(with: .opacity), reduceMotion: reduceMotion))
            }
        case .barcode:
            // Without a camera the typed number still works, and its answer or error shows here.
            if let lookup, showsViewfinder || lookup.state != .idle {
                let status = NativeBarcodeStatus(model: lookup, l10n: l10n, formatter: formatter, contentColorScheme: contentColorScheme,
                                                 hidesResult: sheet != nil, shakes: errorShakes, onCard: cardTapped)
                    .padding(.horizontal, 16)
                if dynamicTypeSize.isAccessibilitySize {
                    // At AX sizes the found card scrolls past 200 pt instead of covering the viewfinder.
                    ScrollView(showsIndicators: false) { status }
                        .frame(maxHeight: 200)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    status
                }
            }
        case .label:
            NativeLabelStatus(read: label, l10n: l10n, formatter: formatter, onUse: useLabel)
                .padding(.horizontal, 16)
        }
    }

    private var modes: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(state.modes) { item in
                Button { switchMode(to: item) } label: {
                    Text(l10n.text(item.titleKey))
                        .bakerType(BakerType.bodyMedium)
                        .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 6 : 0)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(item == mode ? BakerColors.coverDark.onAccent.color : NativeCameraInk.secondary)
                        .background(item == mode ? NativeCameraInk.primary : .clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == item ? .isSelected : [])
                .accessibilityIdentifier("native-camera-mode-\(item.rawValue)")
            }
        }
        .padding(3)
        .background(BakerColors.coverDark.segmentTrack.color, in: RoundedRectangle(cornerRadius: dynamicTypeSize.isAccessibilitySize ? 16 : 40))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-camera-modes")
    }

    /// A shutter for stills and a number-entry action for barcodes.
    @ViewBuilder
    private var shutterSlot: some View {
        switch mode {
        case .photo:
            shutterButton.transition(.opacity)
        case .label:
            labelShutter.transition(.opacity)
        case .barcode:
            BakerOutlineButton(l10n.text("camera.typeNumber")) {
                BakerHaptic.light.fire()
                sheet = .number
            }
            .disabled(lookup == nil)
            .accessibilityShowsLargeContentViewer { Label(l10n.text("camera.typeNumber"), systemImage: "number") }
            .accessibilityIdentifier("native-barcode-type-number")
            .transition(.opacity)
        }
    }

    /// The progress indicator shares the shutter’s fixed frame.
    private var shutterButton: some View {
        let label = l10n.text(isCapturing ? "scan.capturingPhoto" : canRetryCamera ? "scan.tryCameraAgain" : "camera.takePhoto")
        return Button {
            if canRetryCamera { camera.open() } else { capture() }
        } label: {
            ZStack {
                Circle().strokeBorder(NativeCameraInk.primary.opacity(canCapture || canRetryCamera ? 1 : 0.45), lineWidth: 4)
                if isCapturing || pendingShot {
                    ProgressView().tint(NativeCameraInk.primary)
                } else if canRetryCamera {
                    Image(systemName: "arrow.clockwise").font(.title2).foregroundStyle(NativeCameraInk.primary)
                }
            }
            .frame(width: 72, height: 72)
            .contentShape(Circle())
        }
        .buttonStyle(NativeShutterStyle(active: canCapture && !isCapturing, reduceMotion: reduceMotion))
        .disabled((!canCapture && !canRetryCamera) || isCapturing)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: canRetryCamera ? "arrow.clockwise" : "camera") }
        .accessibilityIdentifier(canRetryCamera ? "native-camera-retry-button" : "native-camera-capture-button")
    }

    /// Label's shutter (`.log-shutter`): a cover-ink ring and disc; the disc turns to progress while
    /// the label is read.
    private var labelShutter: some View {
        Button(action: shootLabel) {
            ZStack {
                Circle().strokeBorder(NativeCameraInk.primary, lineWidth: 4).frame(width: 72, height: 72)
                if label.phase == .reading {
                    ProgressView().tint(NativeCameraInk.primary).controlSize(.large)
                } else {
                    Circle().fill(NativeCameraInk.primary).frame(width: 60, height: 60)
                }
            }
            .frame(width: 72, height: 72)
            .opacity(labelReady ? 1 : 0.45)
            .contentShape(Circle())
        }
        .buttonStyle(BakerPressStyle())
        .disabled(label.isReading || !label.phase.acceptsShutter || !labelReady)
        .accessibilityLabel(l10n.text("s5.readTheLabel"))
        .accessibilityIdentifier("native-label-shutter")
    }

    private var libraryPicker: some View {
        NativeCameraGlassButton(systemImage: "photo.on.rectangle", label: l10n.text("camera.library"), diameter: 46) {
            BakerHaptic.light.fire()
            isPhotoPickerPresented = true
        }
        .disabled(label.isReading)
        .accessibilityLabel(l10n.text("camera.library"))
        .accessibilityShowsLargeContentViewer { Label(l10n.text("camera.library"), systemImage: "photo.on.rectangle") }
        .accessibilityIdentifier("native-camera-library-button")
        .transition(.opacity)
    }

    private var manualEntryButton: some View {
        NativeCameraGlassButton(systemImage: "magnifyingglass",
                                label: l10n.text("camera.searchInstead"), diameter: 46) {
            BakerHaptic.light.fire()
            manualEntry()
        }
        .accessibilityIdentifier("native-camera-manual-button")
        .transition(.opacity)
    }
}
