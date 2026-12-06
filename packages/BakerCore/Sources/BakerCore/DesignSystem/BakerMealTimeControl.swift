#if os(iOS)
import SwiftUI
import UIKit

public struct BakerMealTimeControl: View {
    @Binding private var time: Date
    @Environment(\.calendar) private var calendar
    @State private var picking = false
    @State private var activeRange: ClosedRange<Date>?
    private let range: () -> ClosedRange<Date>
    private let text: String?
    private let showsDate: Bool
    private let selectedPreset: Int?
    private let onSelectPreset: ((Int) -> Void)?
    private let identifier: String
    private let pickerIdentifier: String
    private let l10n = BakerLocalization()

    public init(time: Binding<Date>, range: @escaping () -> ClosedRange<Date>, text: String? = nil,
                showsDate: Bool = false, selectedPreset: Int? = nil, identifier: String = "native-log-time",
                pickerIdentifier: String? = nil, onSelectPreset: ((Int) -> Void)? = nil) {
        _time = time
        self.range = range
        self.text = text
        self.showsDate = showsDate
        self.selectedPreset = selectedPreset
        self.identifier = identifier
        self.pickerIdentifier = pickerIdentifier ?? identifier + "-picker"
        self.onSelectPreset = onSelectPreset
    }

    public var body: some View {
        let clock = EntryTimestampFormatter.clockString(for: time)
        let timestamp = showsDate ? time.formatted(date: .abbreviated, time: .omitted) + ", " + clock : clock
        let display = text ?? selectedPreset.map { l10n.text("log.time.\($0)") } ?? timestamp
        Button {
            BakerHaptic.selection.fire()
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            activeRange = range()
            picking = true
        } label: {
            Label(display, systemImage: "clock").monospacedDigit().frame(minHeight: 44)
        }
        .accessibilityLabel([l10n.text("meals.timeEaten"), display].joined(separator: ", "))
        .accessibilityIdentifier(identifier)
        .popover(isPresented: $picking) {
            let bounds = activeRange ?? range()
            ViewThatFits(in: .vertical) {
                controls(in: bounds)
                ScrollView { controls(in: bounds) }
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private func controls(in bounds: ClosedRange<Date>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsDate {
                ForEach([0, -1], id: \.self) { offset in
                    if let day = calendar.date(byAdding: .day, value: offset, to: Date()),
                       let interval = calendar.dateInterval(of: .day, for: day),
                       interval.start <= bounds.upperBound, interval.end > bounds.lowerBound {
                        Button {
                            let date = calendar.date(bySettingHour: calendar.component(.hour, from: time),
                                                     minute: calendar.component(.minute, from: time), second: 0, of: day) ?? day
                            time = min(bounds.upperBound, max(bounds.lowerBound, date))
                        } label: {
                            Text(l10n.text(offset == 0 ? "history.today" : "history.yesterday")).frame(minHeight: 44)
                        }
                        .accessibilityIdentifier(identifier + (offset == 0 ? "-today" : "-yesterday"))
                    }
                }
                DatePicker(l10n.text("log.pickDate"), selection: $time, in: bounds, displayedComponents: .date)
                    .accessibilityIdentifier(identifier + "-date")
            }
            if let onSelectPreset {
                ForEach(FoodLogModel.mealTimes, id: \.self) { option in
                    Button {
                        BakerHaptic.selection.fire()
                        onSelectPreset(option)
                    } label: {
                        Text(l10n.text("log.time.\(option)")).frame(minHeight: 44)
                    }
                    .accessibilityAddTraits(selectedPreset == option ? .isSelected : [])
                    .accessibilityIdentifier(identifier + "-preset-\(option)")
                }
            }
            DatePicker(l10n.text("meals.timeEaten"), selection: $time, in: bounds, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel).labelsHidden()
                .environment(\.locale, Locale(identifier: "en_GB"))
                .accessibilityIdentifier(pickerIdentifier)
        }
        .padding()
    }
}
#endif
