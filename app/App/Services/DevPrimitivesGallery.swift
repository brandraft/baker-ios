import SwiftUI

#if DEBUG
struct PrimitivesGallery: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var round = 100.0
    @State private var other = 113.0
    @State private var kilograms = 72.5
    @State private var reps = 8.0
    @State private var minutes = 30.0
    private let strings = BakerLocalization()

    @State private var plate = 0
    @State private var phase = 0
    @State private var query = ""
    @State private var notice: UUID?
    @State private var name = ""
    @State private var dailyCopy = true
    @State private var paused = false
    @FocusState private var searching: Bool
    @State var page: String
    static let pages = ["gallery", "motion", "specimen", "controls", "field", "groups"]

    private func readout(_ value: Double, unit: String) -> String {
        strings.text("gallery.readout", values: ["value": value.formatted(), "unit": strings.text(unit)])
    }

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        NavigationStack {
            Group {
                switch page {
                case "specimen": ScrollView { specimen.padding(20) }
                case "controls": controls
                case "field":
                    // Today Empty's composition: the 0 sits at 0.382 of the screen height.
                    BakerCenterField(golden: true) {
                        Text(0.formatted()).bakerType(BakerType.loggedEnergy).accessibilityIdentifier("primitives-golden-zero")
                    }
                case "groups", "switches":
                    List {
                        Section {
                            BakerOutbound(name: strings.text("gallery.provider")).bakerGroupedRow(.first)
                            BakerTextLink(strings.text("training.training")) { page = "motion" }.bakerGroupedRow(.last)
                        } header: { Text(strings.text("fe.groups")).bakerGroupHeader() }
                        Section {
                            Toggle(strings.text("s10.dailyCopy"), isOn: $dailyCopy).toggleStyle(.baker).bakerGroupedRow(.first)
                            Toggle(strings.text("fe.paused"), isOn: $paused).toggleStyle(.baker).bakerGroupedRow(.last)
                        } header: { Text(strings.text("fe.controls")).bakerGroupHeader() }
                        Section {
                            BakerFormField(strings.text("customFood.name"), text: $name)
                                .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                        }
                    }.bakerGroupedList()
                    // The switches proof flips both rows on a timer, so a recording needs no taps.
                    .task(id: page) {
                        guard page == "switches" else { return }
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(1.2))
                            paused.toggle()
                            try? await Task.sleep(for: .seconds(1.2))
                            dailyCopy.toggle()
                        }
                    }
                case "motion": ScrollView { motion.padding(20) }
                case "segments":
                    // Proof for the segmented control: each change also re-lays out its parent (a row
                    // appears above it), with no animation of its own. Only the thumb may animate.
                    ScrollView {
                        VStack(spacing: 14) {
                            if phase == 1 { Text(strings.text("fe.after")).bakerType(BakerType.body).frame(height: 29) }
                            BakerSegmentedControl([0, 1], selection: $phase) { strings.text($0 == 0 ? "fe.before" : "fe.after") }
                        }.padding(20)
                    }
                    .task {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(1.2))
                            phase = phase == 0 ? 1 : 0
                        }
                    }
                default: ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        geometry
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Self.pages.dropFirst(), id: \.self) { destination in
                                BakerTextLink(strings.text("fe." + destination)) { page = destination }
                                    .padding(.horizontal, 14)
                                if destination != Self.pages.last { Divider() }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).bakerGroupCard()
                        rulers
                    }.padding(20)
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .bakerUndoToast(notice: $notice, covered: false, message: strings.text("s3.saved")) { phase = max(0, phase - 1) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if page == "controls" || page == "field" {
                    BakerInkDock(camera: { page = "motion" }, add: { page = "gallery" }) {
                        BakerTextLink(strings.text("training.training")) { page = "motion" }
                    }
                }
            }
            .navigationTitle(strings.text("fe." + (page == "switches" ? "groups" : page == "segments" ? "controls" : page)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(Self.pages, id: \.self) { item in
                            Button(strings.text("fe." + item)) { page = item }
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel(strings.text("fe.gallery"))
                }
            }
            .foregroundStyle(palette.ink.color)
            .background(palette.paper.color)
        }.tint(palette.ink.color)
    }

    private var geometry: some View {
        VStack(spacing: 10) {
            if plate >= 4 { BakerMark(size: 96, generation: plate - 4) }
            else {
                let grams = [(154.0, 208.0, 68.0), (10, 4, 0), (0, 8, 5), (10, 0, 0)][plate]
                BakerMacroSquare(protein: grams.0, carbs: grams.1, fat: grams.2).frame(width: 96, height: 96)
            }
            Menu {
                Picker(strings.text("fe.plates"), selection: $plate) {
                    ForEach(0..<6) { n in Text(strings.text("fe.plate" + String(n))).tag(n) }
                }
            } label: {
                Text(strings.text("fe.plate" + String(plate)))
                    .bakerType(BakerType.body).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
            }.buttonStyle(.plain)
        }.frame(maxWidth: .infinity)
    }

    private var motion: some View {
        VStack(spacing: 14) {
            BakerMacroSquare(protein: phase == 0 ? 154 : 60, carbs: phase == 0 ? 208 : 100, fat: phase == 0 ? 68 : 90)
                .frame(width: 96, height: 96)
            BakerSegmentedControl([0, 1], selection: $phase) { strings.text($0 == 0 ? "fe.before" : "fe.after") }
            HStack(alignment: .top, spacing: 8) {
                ForEach(0..<3) { i in
                    let load = Double(30 + i * 2)
                    BakerSetMonolith(load: load, range: 30...34, state: i < phase + 1 ? .completed : i == phase + 1 ? .active : .pending,
                                     label: load.formatted(), height: 65)
                }
            }
            Text(phase == 0 ? 2060.formatted() : 1097.formatted()).bakerType(BakerType.loggedEnergy)
                .bakerNumberTransition(value: phase == 0 ? 2060 : 1097)
            // FE-Scan's exact call pattern (ScanProcessingView): a square photo, the rule hanging below it.
            Color.clear.aspectRatio(1, contentMode: .fit).overlay { BakerExposureBreath(image: Image("ChickenKabsaFixture")) }
                .frame(width: 176).padding(.bottom, BakerExposureBreath.ruleGap + 2)
            BakerPrimaryButton(strings.text("common.save")) {
                phase = phase == 0 ? 1 : 0
                notice = UUID()
            }
        }
    }

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                BakerSearchField(strings.text("training.s8.search"), text: $query, focused: $searching)
                BakerSegmentedControl(options: [BakerSegmentedOption(value: 0, label: strings.text("fe.before")),
                                                BakerSegmentedOption(value: 1, label: strings.text("fe.after"))], value: $phase)
                BakerPrimaryButton(strings.text("common.save"), heldReason: query.isEmpty ? strings.text("fe.enterFood") : nil) { notice = UUID() }
                BakerPrimaryButton(strings.text("common.save"), loading: true) {}
                BakerOutlineButton(strings.text("s10.useApple")) { searching = false }
                BakerOutbound(name: strings.text("gallery.provider"))
                BakerTextLink(strings.text("fe.allSets")) { page = "motion" }
            }.padding(20).bakerGroupCard().padding(16)
        }
    }

    private var specimen: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach([13, 17], id: \.self) { points in
                ForEach([400, 500], id: \.self) { weight in
                    ForEach([false, true], id: \.self) { italic in
                        Text(verbatim: "Newsreader \(points) · \(weight) · " + (italic ? "Italic" : "Roman"))
                            .bakerType(.init(face: .sans, size: Double(points), weight: Double(weight), textStyle: .body, italic: italic))
                    }
                }
            }
            ForEach([9, 36], id: \.self) { points in
                Text(verbatim: "Optical \(points)").bakerType(.init(face: .sans, size: Double(points), weight: 400, textStyle: .body))
            }
            Text(verbatim: "baker 34").bakerType(BakerType.large)
            Text(verbatim: "baker 84").bakerType(BakerType.hero)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rulers: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(readout(round, unit: "scale.grams"))
            BakerScale(value: $round, range: 0...500, step: 5, major: 10, label: BakerLocalization().text("scale.portion"), unit: .grams)
            Text(readout(other, unit: "scale.grams"))
            BakerScale(value: $other, range: 0...500, step: 5, major: 10, label: BakerLocalization().text("scale.portion"), unit: .grams)
                .accessibilityIdentifier("gallery-grams-between-steps")
            Text(readout(kilograms, unit: "scale.kilograms"))
            BakerScale(value: $kilograms, range: 0...150, step: 0.5, major: 10, label: strings.text("gallery.weight"), unit: .kilograms)
                .accessibilityIdentifier("gallery-kg")
            Text(readout(reps, unit: "scale.reps"))
            BakerScale(value: $reps, range: 0...100, step: 1, major: 5, label: strings.text("gallery.reps"), unit: .reps)
            VStack(alignment: .leading, spacing: 8) {
                Text(readout(minutes, unit: "scale.minutes"))
                    .padding(.horizontal, 16)
                BakerScale(value: $minutes, range: 0...180, step: 1, major: 10, label: strings.text("gallery.duration"),
                           unit: .minutes)
                    .accessibilityIdentifier("gallery-minutes")
            }
            .padding(.vertical, 16)
            .bakerCardGround(cornerRadius: BakerRadius.card)
        }.bakerType(BakerType.body)
    }
}
#endif
