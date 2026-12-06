import Foundation
import BakerFoodFacts
import BakerNutrition

// The one capture surface: one full-screen cover, one capture session, three modes
// (prototype `camera` and its `.camera-modes` strip, `barcode`, `label`). The modes change in
// place, like the system Camera: a tap on the strip or a sideways swipe on the viewfinder.

/// A mode of the capture surface, in the strip's order.
public enum CaptureMode: String, CaseIterable, Sendable, Identifiable {
    case photo, barcode, label

    public var id: String { rawValue }

    /// The strip's word for the mode.
    public var titleKey: String { "camera.\(rawValue)Mode" }

    /// The large content viewer's glyph for the mode.
    public var symbol: String {
        switch self {
        case .photo: "camera"
        case .barcode: "barcode"
        case .label: "doc.text.viewfinder"
        }
    }

    /// Barcode reads live, with no shutter (the prototype's `barcode` has none).
    public var hasShutter: Bool { self != .barcode }
    /// A library photo works for a meal and for a label; a barcode is typed instead.
    public var showsLibrary: Bool { self != .barcode }
    /// "Search or type instead" leaves the camera for the log; it belongs to Photo.
    public var showsSearch: Bool { self == .photo }
    /// The photo provider's privacy sign: only a photo can leave the phone.
    public var showsProvider: Bool { self == .photo }
    /// "Type the number" and its keypad panel.
    public var showsTypeNumber: Bool { self == .barcode }
    /// The "On this iPhone" sign: a label is read here and never sent.
    public var showsOnPhone: Bool { self == .label }
    /// Photo shows a card when it sees bars (the meal camera's existing feature); Barcode locks
    /// onto them. Label reads text from a still and ignores bars.
    public var readsBarcodes: Bool { self != .label }
    /// The plate guide frames a meal; the reticle frames bars or a label.
    public var showsPlateGuide: Bool { self == .photo }
}

/// Where the camera opened from. It chooses the first mode and the modes on offer.
public enum CaptureEntry: Equatable, Sendable {
    /// Today's camera button.
    case today
    /// The barcode glyph in Today's "Log food" pill: the same camera, in Barcode.
    case todayBarcode
    /// One of the log hub's Photo, Barcode and Label actions.
    case hub(CaptureMode)
    /// The custom food form's "Scan label": the reading fills that form, so only Label is offered.
    case foodForm
    /// Change food's "Scan its label" in the photo review: the food read replaces the item's, so
    /// only the modes that end in a food are offered (a meal photo would start another review).
    case changeFood

    public var initialMode: CaptureMode {
        switch self {
        case .today: .photo
        case .todayBarcode: .barcode
        case .hub(let mode): mode
        case .foodForm, .changeFood: .label
        }
    }
}

/// What the capture surface shows and which mode is active.
public struct CaptureSurfaceState: Equatable, Sendable {
    /// The modes in the strip, in order.
    public let modes: [CaptureMode]
    public private(set) var mode: CaptureMode
    /// What a label read starts from: empty, or the barcode Open Food Facts didn't know, or the
    /// product whose numbers looked wrong.
    public private(set) var labelDraft: CustomFoodDraft

    /// A sideways drag at least this long changes the mode.
    public static let swipeDistance: Double = 44
    /// …and it must be this much more sideways than vertical, so a downward dismiss never switches.
    public static let swipeDominance: Double = 1.5

    /// `canReadPackets` is false when the build has no diary to save foods in: Barcode and Label
    /// need one, so only Photo is offered.
    public init(entry: CaptureEntry, canReadPackets: Bool = true) {
        switch entry {
        case .foodForm: modes = [.label]
        case .changeFood: modes = [.barcode, .label]
        case .hub(.label): modes = [.label]
        case .today, .todayBarcode, .hub: modes = canReadPackets ? [.photo, .barcode] : [.photo]
        }
        mode = modes.contains(entry.initialMode) ? entry.initialMode : modes[0]
        labelDraft = CustomFoodDraft()
    }

    public var index: Int { modes.firstIndex(of: mode) ?? 0 }

    /// Moves to `next` when it is offered. Returns whether the mode changed (one selection haptic).
    @discardableResult
    public mutating func select(_ next: CaptureMode) -> Bool {
        guard next != mode, modes.contains(next) else { return false }
        mode = next
        if next != .label { labelDraft = CustomFoodDraft() }
        return true
    }

    /// The mode a drag on the viewfinder moves to, or nil. A drag to the left brings the next
    /// mode in from the right, as in the system Camera; the ends don't wrap.
    public func swipeTarget(dx: Double, dy: Double) -> CaptureMode? {
        guard modes.contains(mode) else { return nil }
        guard abs(dx) >= Self.swipeDistance, abs(dx) >= abs(dy) * Self.swipeDominance else { return nil }
        let next = index + (dx < 0 ? 1 : -1)
        return modes.indices.contains(next) ? modes[next] : nil
    }

    /// Applies a finished drag. Returns whether the mode changed.
    @discardableResult
    public mutating func swipe(dx: Double, dy: Double) -> Bool {
        guard let target = swipeTarget(dx: dx, dy: dy) else { return false }
        return select(target)
    }

    /// "Scan the label" from a barcode Open Food Facts didn't know, or "Numbers look wrong?":
    /// the same camera switches to Label, and the read starts from `draft`.
    @discardableResult
    public mutating func readLabel(startingFrom draft: CustomFoodDraft) -> Bool {
        guard modes.contains(.label) || modes.contains(.barcode) else { return false }
        mode = .label
        labelDraft = draft
        return true
    }

    /// The New food draft a finished label read opens with.
    public func draft(applying reading: NutritionLabelReading) -> CustomFoodDraft {
        var draft = labelDraft
        draft.apply(reading)
        return draft
    }
}

/// What the camera does with a barcode lookup's state.
public enum CaptureBarcodeReaction: Equatable, Sendable {
    /// Nothing changes (idle, or a lookup still running).
    case none
    /// The user's own food: straight to its portion.
    case logSaved(Food)
    /// The found card rises over the camera; a tap opens what `cardAction` says.
    case showCard
    /// The `barcode-found` sheet over the camera.
    case openFound(FoodFactsProduct)
    /// The `barcode-missing` sheet: not in Open Food Facts, numbers missing, or unreachable.
    case openMissing(GTIN, BarcodeLookupResult)
    /// The status row shakes once with the warning haptic (the motion table's Error row).
    case shake

    /// `typed`: the number came from the keypad, so its answer opens at once (prototype: Look up
    /// goes straight to `barcode-found` or `barcode-missing`). Scanned bars raise the card first.
    /// In Photo every answer is a card, so a meal photo is never interrupted.
    public static func reaction(to state: BarcodeLookupModel.State, typed: Bool, mode: CaptureMode) -> Self {
        switch state {
        case .idle, .looking: return .none
        case .invalidCode: return .shake
        case let .result(gtin, result):
            if mode == .photo { return .showCard }
            switch result {
            case .saved(let food): return .logSaved(food)
            case .found(let product): return typed ? .openFound(product) : .showCard
            case .incomplete: return typed ? .openMissing(gtin, result) : .showCard
            case .notFound: return .openMissing(gtin, result)
            case .failed: return .shake
            }
        }
    }

    /// What tapping the card (or its Add) does.
    public static func cardAction(_ gtin: GTIN, _ result: BarcodeLookupResult) -> Self {
        switch result {
        case .saved(let food): .logSaved(food)
        case .found(let product): .openFound(product)
        case .incomplete, .notFound, .failed: .openMissing(gtin, result)
        }
    }
}

public extension FoodSearchStage {
    /// The capture mode a DEBUG route opens the camera in, or nil when the route doesn't open it.
    var captureMode: CaptureMode? {
        switch self {
        case .cameraPlate, .cameraDetected: .photo
        case .typeNumber, .barcode, .barcodeScan, .barcodeFound, .barcodeNotFound: .barcode
        case .labelRead: .label
        default: nil
        }
    }

    /// Routes whose Barcode mode opens with the keypad up.
    var opensKeypad: Bool { self == .typeNumber || self == .barcode || self == .barcodeFound || self == .barcodeNotFound }
}
