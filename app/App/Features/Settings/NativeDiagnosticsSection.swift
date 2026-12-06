import SwiftUI
import BakerCloud
import BakerLedger
import BakerNutrition

struct NativeDiagnosticsSection: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let l10n: BakerLocalization
    let store: LocalDiagnosticsStore
    var upload: (@Sendable (DiagnosticsUploadPayload) async throws -> String)? = nil
    var onSent: ((String) -> Void)? = nil
    var subscription: BakerPlusModel? = nil
    var onReplayOnboarding: (() -> Void)? = nil
    #if DEBUG
    @State private var simulateUnsubscribed = TestFlightSubscriptionOverride.simulateUnsubscribed
    #endif
    @State private var note = ""
    @FocusState private var noteFocused: Bool
    @State private var sending = false
    @State private var sentReportID: String?
    @State private var sentCount = 0
    @State private var failed = false
    @State private var eventCount = 0
    @State private var cleared = 0
    @State private var bankVersion: String?

    var body: some View {
        let palette = scheme == .dark ? BakerColors.dark : BakerColors.light
        NavigationStack {
            YouPage(title: l10n.text("settings.diagnosticsTitle")) {
                YouGroup {
                    YouRowLabel(title: l10n.text("fe.profileSchema"), value: l10n.text("fe.profileSchemaVersion", values: ["version": String(LedgerDocument.currentSchemaVersion)]))
                    YouDivider()
                    YouRowLabel(title: l10n.text("fe.profileBank"), value: bankVersion ?? l10n.text("s10.unavailableLower"), oneLine: true)
                    YouDivider()
                    YouRowLabel(title: l10n.text("fe.profileEvents"), value: eventCount.formatted())
                }
                #if DEBUG
                if TestFlightSubscriptionOverride.isAvailable, let subscription {
                    YouGroup {
                        Toggle(isOn: Binding(
                            get: { simulateUnsubscribed },
                            set: { value in
                                simulateUnsubscribed = value
                                TestFlightSubscriptionOverride.simulateUnsubscribed = value
                                Task { await subscription.load() }
                            }
                        )) {
                            Text("Simulate unsubscribed").bakerType(BakerType.body)
                        }
                        .tint(palette.accent.color)
                        .youRow(6)
                        .accessibilityIdentifier("native-diagnostics-simulate-unsubscribed")
                        if let onReplayOnboarding {
                            YouDivider()
                            YouLinkRow(title: "Replay onboarding") {
                                dismiss()
                                onReplayOnboarding()
                            }
                            .accessibilityIdentifier("native-diagnostics-replay-onboarding")
                        }
                    }
                    .padding(.top, 16)
                }
                #endif
                if resolvedUploader != nil {
                    YouGroup {
                        TextField(l10n.text("settings.diagnosticsNotePlaceholder"), text: $note,
                                  prompt: Text(l10n.text("settings.diagnosticsNotePlaceholder")).foregroundStyle(palette.ink3.color),
                                  axis: .vertical)
                            .textFieldStyle(.plain)
                            .focused($noteFocused)
                            .lineLimit(2...5)
                            .bakerType(BakerType.body)
                            .bakerInputWell(focused: noteFocused)
                            .padding(14)
                            .accessibilityIdentifier("native-diagnostics-note")
                            .onChange(of: note) { _, value in
                                if value.utf16.count > DiagnosticsUploadPayload.maxNoteLength {
                                    note = DiagnosticsUploadPayload.clampNote(value)
                                }
                            }
                    }
                    .padding(.top, 16)
                }
                YouFootnote(text: l10n.text("settings.diagnosticsFooter"))
                BakerActionButton(l10n.text("settings.diagnosticsClearShort"), role: .destructive, tapHaptic: nil) {
                    BakerHaptic.warning.fire()
                    store.clear()
                    eventCount = store.eventCount
                    cleared += 1
                }
                .disabled(sending)
                .accessibilityLabel(l10n.text("settings.diagnosticsClear"))
                .accessibilityIdentifier("native-settings-diagnostics-clear")
                .padding(.horizontal, BakerSpacing.screen)
                .padding(.top, 16)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if failed {
                        Text(l10n.text("settings.diagnosticsSendFailed"))
                            .bakerType(BakerType.foot)
                            .foregroundStyle(Color.red)
                    }
                    if let sentReportID, sentCount > 0 {
                        BakerSaveNotice(l10n.text("settings.diagnosticsSent", values: ["id": sentReportID]), trigger: sentCount)
                    }
                    if cleared > 0 { BakerSaveNotice(l10n.text("s10.diagnosticsCleared"), trigger: cleared) }
                    if resolvedUploader != nil {
                        BakerActionButton(l10n.text("settings.diagnosticsSend"),
                                          systemImage: "paperplane",
                                          loading: sending,
                                          loadingTitle: l10n.text("settings.diagnosticsSending")) {
                            sendReport()
                        }
                        .accessibilityIdentifier("native-settings-diagnostics")
                    }
                }
                .padding(.horizontal, BakerSpacing.screen).padding(.vertical, 8)
                .bakerFooterGround(BakerSemanticColor.page.color)
            }
            .bakerReadOnlySheetChrome(title: l10n.text("settings.diagnosticsTitle"), doneIdentifier: "native-diagnostics-done")
            .task {
                eventCount = store.eventCount
                bankVersion = (try? FoodBank.bundledManifest()).map { l10n.text("fe.profileBankVersion", values: ["version": $0.dataVersion]) }
            }
        }
    }

    private func sendReport() {
        guard !sending else { return }
        noteFocused = false
        sending = true
        failed = false
        let currentNote = note
        Task { @MainActor in
            defer { sending = false }
            do {
                let rawReport = try store.compactReport()
                let version = ProcessInfo.processInfo.operatingSystemVersion
                let info = Bundle.main.infoDictionary
                let payload = DiagnosticsUploadPayload(
                    generatedAt: ISO8601DateFormatter().string(from: Date()),
                    appVersion: info?["CFBundleShortVersionString"] as? String ?? "development",
                    build: info?["CFBundleVersion"] as? String ?? "0",
                    osVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
                    note: currentNote,
                    report: rawReport
                )
                guard let uploader = resolvedUploader else { throw DiagnosticsUploadError.temporarilyUnavailable }
                let reportId = try await uploader(payload)
                BakerHaptic.success.fire()
                note = ""
                if let onSent {
                    onSent(reportId)
                    dismiss()
                } else {
                    sentReportID = reportId
                    sentCount += 1
                }
            } catch {
                BakerHaptic.warning.fire()
                failed = true
            }
        }
    }

    private var resolvedUploader: (@Sendable (DiagnosticsUploadPayload) async throws -> String)? {
        if let upload { return upload }
        return Self.defaultUploader
    }

    private static var defaultUploader: (@Sendable (DiagnosticsUploadPayload) async throws -> String)? {
        if DevRouteGate.isEnabled && DevLaunchArguments.parse(CommandLine.arguments) != nil {
            return { @Sendable _ in "dev-local" }
        }
        guard let baseURL = BakerRuntime.configuredScanProxyURL() else { return nil }
        let client = DiagnosticsUploadClient(baseURL: baseURL)
        return { @Sendable payload in try await client.upload(payload) }
    }
}
