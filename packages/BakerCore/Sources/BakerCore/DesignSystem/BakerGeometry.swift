import SwiftUI

public enum BakerGeometry {
    public enum Tick { case major, mid, minor }

    public static func tick(_ index: Int, major: Int) -> Tick {
        guard major > 0 else { return .minor }
        if index.isMultiple(of: major) { return .major }
        return Double(index).truncatingRemainder(dividingBy: Double(major) / 2) == 0 ? .mid : .minor
    }

    /// Where a text box's top goes so its baseline lands on `baseline` (an SVG `<text y>`).
    public static func textTop(baseline: CGFloat, ascender: CGFloat) -> CGFloat {
        baseline - ascender
    }

    public static func select(_ proposed: Double, range: ClosedRange<Double>, step: Double, major: Int) -> (value: Double, round: Bool) {
        guard step > 0, major > 0 else { return (range.lowerBound, false) }
        let clamped = min(range.upperBound, max(range.lowerBound, proposed))
        let index = ((clamped - range.lowerBound) / step).rounded()
        return (min(range.upperBound, range.lowerBound + index * step), Int(index).isMultiple(of: major))
    }

    /// The ruler (`BakerScale`): where its ticks sit and where a drag lands. Tick `i` is drawn at
    /// `width / 2 + i * spacing - offset`, so the tick under the needle depends on the offset alone,
    /// never on when or how wide the ruler was first laid out.
    public enum Ruler {
        /// Lift speed, in points a second, at or below which a drag carries no momentum: a slow drag
        /// lands on the step nearest the finger.
        public static let flickSpeed: Double = 400
        /// Momentum per point a second above `flickSpeed`: UIScrollView's normal deceleration
        /// (0.998 a millisecond) projects `v * 0.998 / (1 - 0.998) / 1000`.
        public static let momentum: Double = 0.499
        /// Past either end the ticks move this much per point of finger travel.
        public static let resistance: Double = 0.35

        /// The number of steps between the range's bounds.
        public static func count(range: ClosedRange<Double>, step: Double) -> Int {
            step > 0 ? Int(((range.upperBound - range.lowerBound) / step).rounded()) : 0
        }

        /// The step under the needle for a value. A value between steps (113 g at step 5) shows the
        /// nearest step; a value outside the range shows the nearest end.
        public static func index(for value: Double, range: ClosedRange<Double>, step: Double) -> Int {
            guard step > 0 else { return 0 }
            return min(max(Int(((value - range.lowerBound) / step).rounded()), 0), count(range: range, step: step))
        }

        /// The offset that puts step `index` under the needle. The ruler opens here.
        public static func offset(index: Int, spacing: Double) -> Double {
            Double(index) * spacing
        }

        /// The offset while the finger is down: the ticks follow the finger one to one from
        /// touch-down (a finger moving left moves the ticks left and raises the value).
        public static func dragged(from start: Double, translation: Double, count: Int, spacing: Double) -> Double {
            let raw = start - translation
            let end = Double(max(0, count)) * spacing
            if raw < 0 { return raw * resistance }
            if raw > end { return end + (raw - end) * resistance }
            return raw
        }

        /// The step a drag lands on when the finger lifts with the ticks at `offset`, moving at
        /// `velocity` points a second (positive raises the value). Below `flickSpeed` that is the
        /// step nearest the lift; a flick carries on as a scroll view would.
        public static func landing(offset: Double, velocity: Double, count: Int, spacing: Double) -> Int {
            guard spacing > 0 else { return 0 }
            let speed = abs(velocity)
            let carry = speed > flickSpeed ? (speed - flickSpeed) * momentum * (velocity < 0 ? -1 : 1) : 0
            return min(max(Int(((offset + carry) / spacing).rounded()), 0), max(0, count))
        }

        /// The step under the needle with the ticks at `offset`: what a drag or a glide writes each frame.
        public static func step(at offset: Double, count: Int, spacing: Double) -> Int {
            landing(offset: offset, velocity: 0, count: count, spacing: spacing)
        }

        /// The ticks' path from a lift to its landing, run one display frame at a time. It leaves at the
        /// lift's speed and slows exponentially onto the landing step, never past it, so every frame can
        /// write the step under the needle. A slow lift settles onto the nearest step in a few frames.
        /// A touch stops it at `offset(at:)`, where the next drag starts.
        public struct Glide: Equatable, Sendable {
            /// The time constant of a settle and the longest a flick's may be, in seconds.
            public static let settle: Double = 0.06
            public static let longest: Double = 0.45
            /// A glide is done once it is this close to its landing, in points.
            public static let arrival: Double = 0.25

            public let start: Double
            public let landing: Int
            public let target: Double
            public let timeConstant: Double

            /// `velocity` is the lift's speed in points a second (positive raises the value).
            public init(from offset: Double, velocity: Double, count: Int, spacing: Double) {
                start = offset
                landing = Ruler.landing(offset: offset, velocity: velocity, count: count, spacing: spacing)
                target = Ruler.offset(index: landing, spacing: spacing)
                let distance = abs(target - offset)
                let speed = abs(velocity)
                timeConstant = speed > flickSpeed && distance > 0 ? min(Self.longest, max(Self.settle, distance / speed)) : Self.settle
            }

            /// Where the ticks are `elapsed` seconds after the lift.
            public func offset(at elapsed: Double) -> Double {
                target - (target - start) * exp(-max(0, elapsed) / timeConstant)
            }

            public func isDone(at elapsed: Double) -> Bool {
                abs(target - offset(at: elapsed)) < Self.arrival
            }
        }

        /// The steps a ruler `width` wide shows at `offset`, one extra each side.
        public static func visible(offset: Double, width: Double, spacing: Double, count: Int) -> ClosedRange<Int>? {
            guard spacing > 0, count >= 0 else { return nil }
            let first = max(0, Int(((offset - width / 2) / spacing).rounded(.down)) - 1)
            let last = min(count, Int(((offset + width / 2) / spacing).rounded(.up)) + 1)
            return first <= last ? first...last : nil
        }
    }
}
