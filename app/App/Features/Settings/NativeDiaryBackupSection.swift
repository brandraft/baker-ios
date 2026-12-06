import SwiftUI
import UIKit
import UniformTypeIdentifiers
import BakerLedger

struct NativeDiaryBackupActions {
    let export: () async throws -> URL
    let importBackup: (URL) async throws -> LedgerImportSummary
    /// The user's choice to keep daily copies in iCloud Drive.
    var iCloudSnapshots: Binding<Bool>
    var settings: () -> AppSettings
    let historyChanged: () async -> Void

    /// The files the Import picker offers.
    static let importTypes: [UTType] = [.bakerBackup, .zip, .data]

    /// What the import alert says: whether it imported, and its message.
    struct ImportOutcome {
        let imported: Bool
        let message: String
    }

    /// Imports the file the picker returned, inside its security scope, and
    /// returns the alert to show. Nil when the user cancelled the picker.
    @MainActor
    func importPicked(_ result: Result<URL, Error>, l10n: BakerLocalization) async -> ImportOutcome? {
        switch result {
        case .failure(let error):
            // Dismissing the picker is not an import failure.
            if (error as NSError).code == NSUserCancelledError { return nil }
            return ImportOutcome(imported: false, message: l10n.text("settings.importFailed"))
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let summary = try await importBackup(url)
                return ImportOutcome(imported: true, message: l10n.text("settings.importDoneMessage", values: [
                    "added": String(summary.mealsAdded), "updated": String(summary.mealsUpdated),
                    "kept": String(summary.mealsKept + summary.mealsSkippedAsDeleted),
                    "deleted": String(summary.mealsDeleted)
                ]))
            } catch {
                return ImportOutcome(imported: false, message: l10n.text(LocalLedgerBackupService.importFailureKey(for: error)))
            }
        }
    }
}

extension EnvironmentValues {
    /// Daily copies in iCloud Drive; nil hides the switch.
    @Entry var cloudSnapshots: CloudSnapshotService? = nil
}

private struct DiaryShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Backups: the `.bakerbackup` file with its counts, Export and Import, and the daily copy
/// to the user's own iCloud Drive, whose provider label appears when it is turned on.
struct NativeBackupPage: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.cloudSnapshots) private var cloudSnapshots
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let l10n: BakerLocalization
    let actions: NativeDiaryBackupActions
    let counts: SettingsColophon?
    @State private var copyDays: Set<String> = []
    @State private var lastCopy: Date?
    @State private var cloudAvailable = true
    @State private var busy = false
    @State private var showsProgress = false
    /// The switch while turning copies on: on under the finger, before iCloud Drive is confirmed.
    @State private var turningOn = false
    @State private var choosingBackup = false
    @State private var shareFile: DiaryShareFile?
    @State private var exportedURL: URL?
    @State private var message: String?
    @State private var imported = false
    /// The daily copy's one note, shown under its row (never as an alert).
    @State private var copyNote: String?

    private var palette: BakerPalette { scheme == .dark ? BakerColors.dark : BakerColors.light }
    private var dailyOn: Bool { actions.iCloudSnapshots.wrappedValue }

    var body: some View {
        YouPage(title: l10n.text("s10.backups")) {
            YouGroup {
                VStack(spacing: 8) {
                    exportButton
                    importButton
                }.padding(BakerSpacing.screen)
                NativeMacroFactorActions(l10n: l10n, historyChanged: actions.historyChanged, busy: $busy)
            }
            if let cloudSnapshots {
                YouGroup { dailyCopyRow(cloudSnapshots) }
                    .padding(.top, 18)
                    .task(id: dailyOn) { await refreshCloudStatus(cloudSnapshots) }
            }
            if let counts {
                YouFootnote(text: countsLine(counts))
            }
            YouFootnote(text: l10n.text("s10.backupFoot"))
        }
        .disabled(busy)
        // The spinner floats over the page after a beat, so a quick export or restore shows none and a
        // slow one never moves the centred groups.
        .overlay(alignment: .bottom) {
            if busy && showsProgress { ProgressView().padding(.bottom, 24).transition(.opacity) }
        }
        .task(id: busy) {
            showsProgress = false
            guard busy else { return }
            try? await Task.sleep(for: .seconds(BakerMotion.push))
            if !Task.isCancelled && busy { showsProgress = true }
        }
        .sheet(item: $shareFile, onDismiss: {
            if let exportedURL { try? FileManager.default.removeItem(at: exportedURL) }
            exportedURL = nil
        }) { file in
            DiaryShareSheet(url: file.url)
        }
        .fileImporter(isPresented: $choosingBackup, allowedContentTypes: NativeDiaryBackupActions.importTypes) { result in
            busy = true
            Task { @MainActor in
                defer { busy = false }
                if let outcome = await actions.importPicked(result, l10n: l10n) {
                    if outcome.imported { BakerHaptic.success.fire() } else { BakerHaptic.warning.fire() }
                    imported = outcome.imported
                    message = outcome.message
                }
            }
        }
        .alert(imported ? l10n.text("settings.importDoneTitle") : l10n.text("settings.sectionDiary"),
               isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(l10n.text("common.ok"), role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var exportButton: some View {
        BakerPrimaryButton(l10n.text("fe.profileExport")) {
            BakerHaptic.light.fire()
            busy = true
            Task { @MainActor in
                defer { busy = false }
                do {
                    let url = try await actions.export()
                    exportedURL = url
                    shareFile = DiaryShareFile(url: url)
                } catch {
                    BakerHaptic.warning.fire()
                    imported = false
                    message = l10n.text("settings.exportFailed")
                }
            }
        }
        .accessibilityIdentifier("native-settings-export-diary")
    }

    private var importButton: some View {
        BakerOutlineButton(l10n.text("fe.profileRestore")) {
            BakerHaptic.light.fire()
            choosingBackup = true
        }
        .accessibilityIdentifier("native-settings-import-diary")
    }

    private func dailyCopyRow(_ service: CloudSnapshotService) -> some View {
        let week = BackupWeek(savedDays: copyDays, today: LedgerDay.string(for: Date()), locale: locale)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    // The provider label sits beside the name, as the gallery row draws it; the status reads under both.
                    (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))) {
                        Text(l10n.text("s10.dailyCopy")).bakerType(BakerType.body)
                        Text(l10n.text("fe.profileCloud")).bakerType(BakerType.metadata)
                    }
                    Group {
                        if dailyOn {
                            Text(statusText).bakerType(BakerType.foot).monospacedDigit()
                                .foregroundStyle(palette.textSecondary.color).transition(.opacity)
                        } else {
                            Text(l10n.text("s10.off")).bakerType(BakerType.foot).foregroundStyle(palette.textSecondary.color)
                                .transition(.opacity)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(l10n.text("s10.dailyCopyLabel"), isOn: Binding(get: { dailyOn || turningOn }, set: { on in
                    BakerHaptic.selection.fire()
                    if on {
                        turningOn = true
                        Task { await turnOn(service) }
                    } else {
                        withAnimation(BakerMotion.resolved(.easeOut(duration: BakerMotion.micro), reduceMotion: reduceMotion)) {
                            actions.iCloudSnapshots.wrappedValue = false
                            copyNote = nil
                        }
                    }
                }))
                .disabled(turningOn)
                .labelsHidden()
                .tint(nil)
                .accessibilityHint(l10n.text("settings.diaryFooter"))
                .accessibilityIdentifier("native-settings-icloud-copies")
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 52)
            if dailyOn {
                HStack {
                    ForEach(week.days) { day in
                        VStack(spacing: 7) {
                            Circle()
                                .fill(day.newest ? palette.ink.color : day.saved ? palette.textPrimary.color.opacity(0.82) : palette.fill2.color)
                                .frame(width: 14, height: 14)
                                .background(Circle().fill(day.newest ? palette.paper2.color : .clear).padding(-3))
                            Text(day.initial).bakerType(BakerType.cap)
                                .fontWeight(day.newest ? .semibold : .medium)
                                .foregroundStyle(day.newest ? palette.textPrimary.color : palette.textTertiary.color)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.leading, 16).padding(.trailing, 18).padding(.top, 4).padding(.bottom, 16)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(week.accessibilityLabel(l10n: l10n))
                .transition(.opacity)
            }
            if let note = copyNote ?? (dailyOn && !cloudAvailable ? l10n.text("settings.iCloudUnavailable") : nil) {
                Text(note).bakerType(BakerType.foot).foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16).padding(.trailing, 16).padding(.bottom, 14)
                    .transition(.opacity)
                    .accessibilityIdentifier("native-settings-icloud-note")
            }
        }
    }

    /// "3 meals · 1 workout · ≈ 18 KB", with photos only when the backup holds some.
    private func countsLine(_ counts: SettingsColophon) -> String {
        let f = NutritionFormatter()
        var parts = [
            l10n.text(counts.meals == 1 ? "fe.profileMealOne" : "fe.profileMealCount", values: ["count": f.integer(counts.meals)]),
            l10n.text(counts.sessions == 1 ? "fe.profileWorkoutOne" : "fe.profileWorkoutCount", values: ["count": f.integer(counts.sessions)])
        ]
        if counts.photos > 0 {
            parts.append(l10n.text(counts.photos == 1 ? "fe.profilePhotoOne" : "fe.profilePhotoCount", values: ["count": f.integer(counts.photos)]))
        }
        parts.append(l10n.text("s10.estimatedSize", values: ["size": counts.formattedSize]))
        return parts.joined(separator: " · ")
    }

    private var statusText: String {
        if let lastCopy { return BackupWeek.lastCopy(lastCopy, l10n: l10n, locale: locale) }
        return l10n.text(cloudAvailable ? "s10.noCopyYet" : "s10.unavailableLower")
    }
}

extension NativeBackupPage {
    /// Turns copies on. iCloud Drive is checked before the setting changes, so the iCloud rows
    /// only open when copies can really be made. Without it the switch goes back off; either way
    /// at most one note explains, under the row.
    @MainActor
    private func turnOn(_ service: CloudSnapshotService) async {
        let animation = BakerMotion.resolved(.easeOut(duration: BakerMotion.micro), reduceMotion: reduceMotion)
        guard await service.isAvailable() else {
            BakerHaptic.warning.fire()
            withAnimation(animation) {
                turningOn = false
                copyNote = DailyCopyResult.unavailable.noteKey.map { l10n.text($0) }
            }
            return
        }
        withAnimation(animation) {
            actions.iCloudSnapshots.wrappedValue = true
            turningOn = false
            copyNote = nil
        }
        // The first copy holds the page like Export and Import do, so neither can race it for
        // the day's file name; a quick write still shows no spinner.
        busy = true
        let result = await DailyCopyResult.write(service, settings: actions.settings())
        busy = false
        if result != .on { BakerHaptic.warning.fire() }
        withAnimation(animation) {
            if !result.keepsCopiesOn { actions.iCloudSnapshots.wrappedValue = false }
            copyNote = result.noteKey.map { l10n.text($0) }
        }
        await refreshCloudStatus(service)
    }

    @MainActor
    private func refreshCloudStatus(_ service: CloudSnapshotService) async {
        guard dailyOn else { lastCopy = nil; copyDays = []; return }
        copyDays = await service.savedDays()
        lastCopy = await service.latest()
        cloudAvailable = await service.isAvailable()
    }
}

private struct DiaryShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension UTType {
    static let bakerBackup = UTType(exportedAs: "dev.brandraft.baker.backup", conformingTo: .zip)
}
