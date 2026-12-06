import Foundation

/// Real pipeline stages the scan processing "thinking lens" binds to
/// (geometry-motion-spec 2b). The progress ring maps from these — never a timer.
///
/// upload complete → 30%, provider responded → 75%, resolution done → 100%.
/// Between stages the ring may creep at most +5% so motion never lies.
public enum ScanProcessingStage: String, Equatable, Sendable, CaseIterable {
    /// Just entered the screen — uploading the photo.
    case uploading
    /// Upload finished; waiting on the perception provider.
    case uploaded
    /// Provider responded; finding the foods in the food bank.
    case providerResponded
    /// Deterministic nutrition resolution complete.
    case resolved

    /// The floor progress fraction this stage represents (0...1).
    public var progress: Double {
        switch self {
        case .uploading: return 0.08
        case .uploaded: return 0.30
        case .providerResponded: return 0.75
        case .resolved: return 1.0
        }
    }

    /// The stage caption key. The third line is the trust claim, on purpose.
    public var captionKey: String {
        switch self {
        case .uploading, .uploaded:
            return "scan.stageIdentify"
        case .providerResponded:
            return "scan.stagePortion"
        case .resolved:
            return "scan.stageCompute"
        }
    }
}

public enum ScanProcessingProgressPolicy {
    /// The most the ring may creep beyond a stage's floor before the next stage
    /// lands, so motion feels alive without lying about progress.
    public static let maxCreep = 0.05

    /// Clamp a proposed display progress so it never runs ahead of the stage by
    /// more than ``maxCreep`` and never regresses.
    public static func clampedProgress(
        stage: ScanProcessingStage,
        proposed: Double,
        previous: Double
    ) -> Double {
        let ceiling: Double
        switch stage {
        case .resolved:
            ceiling = 1.0
        default:
            ceiling = min(1.0, stage.progress + maxCreep)
        }
        let bounded = min(max(proposed, stage.progress), ceiling)
        return max(bounded, previous)
    }

    /// Whether the caption should cross-fade to a new stage's caption.
    public static func captionKey(for stage: ScanProcessingStage) -> String {
        stage.captionKey
    }
}
