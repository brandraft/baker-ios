import SwiftUI
import BakerNutrition

/// "Create a food" and the label scan: one editable form. A label photo is read on the device
/// and only fills the fields; the user checks them and saves. Values are per serving or per
/// 100 g as the label prints them; `CustomFoodDraft` converts to per 100 g on save.
struct NativeCustomFoodForm: View {
    private enum ReadState: Equatable { case reading, done, failed }

    private let originalDraft: CustomFoodDraft
    @State private var draft: CustomFoodDraft
    @State private var capturing = false
    @State private var readState: ReadState?
    @State private var saving = false
    @State private var saveFailed = false
    @State private var showsMore = false
    @State private var appliedStart = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var labelZoom
    @LogPalette private var palette

    @Environment(\.dismiss) private var dismiss
    let title: String
    /// Dev routes only: OCR lines to read instead of a photo.
    let devLabelLines: [String]?
    let l10n: BakerLocalization
    let save: @MainActor (CustomFoodDraft) async throws -> Food
    let onFood: (Food) -> Void
    /// Set when the form is a sheet over the camera: "Scan label" hands the draft back, and that
    /// camera turns to Label in place. The form opens a camera of its own only when it isn't
    /// already inside one, so a camera never stacks on a camera.
    let onScanLabel: ((CustomFoodDraft) -> Void)?
    /// Set when the form is the root of a sheet (over the camera): the close button, top left.
    let onClose: (() -> Void)?

    init(draft: CustomFoodDraft, title: String, devLabelLines: [String]? = nil,
         l10n: BakerLocalization, save: @escaping @MainActor (CustomFoodDraft) async throws -> Food, onFood: @escaping (Food) -> Void,
         onScanLabel: ((CustomFoodDraft) -> Void)? = nil, onClose: (() -> Void)? = nil) {
        _draft = State(initialValue: draft)
        originalDraft = draft
        self.title = title
        self.devLabelLines = devLabelLines
        self.l10n = l10n
        self.save = save
        self.onFood = onFood
        self.onScanLabel = onScanLabel
        self.onClose = onClose
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                identity
                BakerActionButton(l10n.text("customFood.scanLabel"), role: .secondary, size: .compact,
                                  systemImage: "text.viewfinder", loading: readState == .reading, action: openCamera)
                    .mealZoomSource(id: "form-label", namespace: labelZoom)
                    .accessibilityHint(l10n.text("customFood.scanLabelDetail"))
                    .accessibilityIdentifier("native-custom-food-scan-label")
                basisPicker
                    .accessibilityIdentifier("native-custom-food-basis")
                    .padding(.top, 2)
                serving
                nutrientRow(.energy).bakerGroupCard()
                BakerFormSection(l10n.text("log.macrosGrams")) {
                    nutrientRow(.protein)
                    Divider()
                    nutrientRow(.carbs)
                    Divider()
                    nutrientRow(.fat)
                }
                if saveFailed { Text(l10n.text("customFood.saveFailed")) }
                if let problem = draft.problem, problem == .invalidNumber || problem == .implausible {
                    Text(l10n.text("customFood.problem.\(problem.rawValue)")).font(.footnote)
                        .accessibilityIdentifier("native-custom-food-problem")
                }
                if draft.isLiquid {
                    Text(l10n.text("customFood.liquidNote")).bakerType(BakerType.foot)
                        .foregroundStyle(palette.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                if let barcode = draft.barcode {
                    HStack(spacing: 8) {
                        Image(systemName: "barcode").bakerType(BakerType.body).accessibilityHidden(true)
                        Text(BarcodeLookupModel.groupedCode(barcode.value)).bakerType(BakerType.metadata).monospacedDigit()
                            .tracking(1.5)
                    }
                    .foregroundStyle(palette.textSecondary.color)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(l10n.text("customFood.barcode"))
                    .accessibilityValue(Text(verbatim: barcode.value).speechSpellsOutCharacters())
                    .padding(.top, 18)
                    if draft.isNewIndependentBarcodedFood && BakerRuntime.configuredScanProxyURL() != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(isOn: $draft.shareProductInfo) {
                                Text(l10n.text("customFood.shareBarcode"))
                                    .bakerType(BakerType.body)
                                    .foregroundStyle(palette.ink.color)
                            }
                            .tint(palette.accent.color)
                            .accessibilityIdentifier("native-custom-food-share-barcode")
                            Text(l10n.text("customFood.shareBarcodeFooter"))
                                .bakerType(BakerType.foot)
                                .foregroundStyle(palette.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 12)
                    }
                }
                readLine.padding(.top, 10)
                more
            }
            .padding(.horizontal, BakerSpacing.screen)
            .padding(.vertical, 16)
        }
        .accessibilityIdentifier("native-custom-food-form")
        .textFieldStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .background(palette.background.color.ignoresSafeArea())
        .disabled(saving)
        .bakerFormSheetChrome(title: draft.readFromLabel ? l10n.text("feScan.labelRead") : title,
                              canSave: draft.canSave && readState != .reading, saving: saving, isDirty: draft != originalDraft,
                              saveIdentifier: "native-custom-food-save", cancelIdentifier: "native-custom-food-close",
                              onCancel: onClose ?? { dismiss() }, onSave: submit)
        .fullScreenCover(isPresented: onScanLabel == nil ? $capturing : .constant(false)) {
            // The one camera, offering only Label: its reading fills this form.
            NativeCaptureSurface(
                entry: .foodForm, canReadPackets: true, l10n: l10n, contentColorScheme: colorScheme,
                fixture: NativeScannerFixture.isActive ? NativeCaptureFixture.route(stage: .labelRead) : nil,
                onCancel: { capturing = false },
                onLabelReading: { reading in
                    capturing = false
                    draft.apply(reading)
                    readState = .done
                }
            )
            .mealZoomDestination(id: "form-label", namespace: labelZoom)
            // A cover or sheet doesn't inherit a dev text size override; on a phone this is the system size.
            .dynamicTypeSize(dynamicTypeSize)
        }
        .onAppear(perform: start)
    }

    /// FE-0's segmented control: Ink/Parchment polarity in both appearances, stacked at AX sizes.
    private var basisPicker: some View {
        BakerSegmentedControl([CustomFoodDraft.Basis.perServing, .per100], selection: $draft.basis) { basis in
            l10n.text(basis == .per100 ? "customFood.per100" : "customFood.perServing")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l10n.text("customFood.basis"))
    }

    // MARK: Identity

    private var identity: some View {
        BakerFormSection(l10n.text("customFood.name")) {
            BakerFormField(l10n.text("common.name"), text: $draft.name, prompt: l10n.text("customFood.name"),
                           accessibilityIdentifier: "native-custom-food-name")
            Divider()
            BakerFormField(l10n.text("customFood.brand"), text: $draft.brand, prompt: l10n.text("common.optional"),
                           accessibilityIdentifier: "native-custom-food-brand")
        }
    }

    /// Where the values came from: read on this iPhone, or why the label couldn't be read.
    @ViewBuilder
    private var readLine: some View {
        switch readState {
        case .reading?:
            Text(l10n.text("customFood.reading")).bakerType(BakerType.foot).foregroundStyle(palette.textSecondary.color)
        case .done?:
            Text(l10n.text("customFood.readDone"))
                .fixedSize(horizontal: false, vertical: true)
                .bakerType(BakerType.foot).foregroundStyle(palette.textSecondary.color)
                .accessibilityIdentifier("native-custom-food-read-done")
        case .failed?:
            Label(l10n.text("customFood.readFailed"), systemImage: "exclamationmark.circle")
                .bakerType(BakerType.foot).foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("native-custom-food-read-failed")
        case nil:
            EmptyView()
        }
    }

    // MARK: Values

    /// The serving's name and weight; per 100 g needs neither, so the weight is optional there.
    private var serving: some View {
        BakerFormSection(l10n.text(draft.basis == .per100 ? "customFood.per100" : "customFood.perServing")) {
            BakerFormField(l10n.text("log.servingName"), text: $draft.servingName, prompt: l10n.text("log.servingPlaceholder"),
                           accessibilityIdentifier: "native-custom-food-serving-name")
            Divider()
            BakerNumberField(l10n.text(draft.isLiquid ? "customFood.servingGrams" : "customFood.servingWeightGrams"),
                             text: $draft.servingGrams, prompt: "0", unit: draft.isLiquid ? l10n.text("log.ml") : nil,
                             accessibilityIdentifier: "native-custom-food-serving")
        }
    }

    /// The optional nutrients, in one card under "More".
    private var more: some View {
        DisclosureGroup(isExpanded: $showsMore) {
            VStack(spacing: 0) {
                ForEach(Array(CustomFoodDraft.optionalKeys.enumerated()), id: \.element) { index, key in
                    if index > 0 { Rectangle().fill(palette.hairline.color).frame(height: 0.5).padding(.leading, 16) }
                    nutrientRow(key)
                }
            }
            .bakerGroupCard()
        } label: {
            Text(l10n.text("customFood.sectionMore")).bakerType(BakerType.bodyMedium)
                .frame(minHeight: 44)
        }
        .tint(palette.ink2.color)
    }

    private func start() {
        guard !appliedStart else { return }
        appliedStart = true
        if let devLabelLines { apply(devLabelLines) }
    }

    /// The session starts here, in parallel with the cover's zoom.
    private func openCamera() {
        if let onScanLabel {
            onScanLabel(draft)
            return
        }
        if !NativeScannerFixture.isActive { NativeCaptureSession.shared.open() }
        capturing = true
    }

    private func apply(_ lines: [String]) {
        let reading = NutritionLabelParser.parse(lines)
        guard !reading.isEmpty else {
            readState = .failed
            return
        }
        draft.apply(reading)
        readState = .done
    }

    // MARK: Fields

    private func nutrientRow(_ key: NutrientKey) -> some View {
        let optional = CustomFoodDraft.optionalKeys.contains(key)
        return BakerNumberField(l10n.text(key == .energy ? "log.caloriesKcal" : "nutrient.\(key.rawValue)"),
                                text: Binding(get: { draft.values[key] ?? "" }, set: { draft.values[key] = $0 }),
                                prompt: key == .energy ? draft.energyFromMacros.map(CustomFoodDraft.format) ?? "0" : "0",
                                unit: optional ? key.unit : nil, accessibilityIdentifier: "native-custom-food-\(key.rawValue)")
    }

    private func submit() {
        guard !saving, draft.canSave else { return }
        saveFailed = false
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                let food = try await save(draft)
                BakerHaptic.success.fire()
                onFood(food)
            } catch {
                BakerHaptic.warning.fire()
                saveFailed = true
            }
        }
    }
}

/// The soft edge where scrolled fields pass under the back button (P1-12: they slid under it
/// with no fade).
struct SoftTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}
