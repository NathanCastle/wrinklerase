import Foundation

/// The user's relaxed face. Resting blendshape scores vary a lot between people
/// and camera angles, so expressions are measured relative to this.
struct Baseline: Codable, Equatable, Sendable {
    var scores: ExpressionValues
    var yaw: Double
    var pitch: Double

    /// Used until the user calibrates.
    static let uncalibrated = Baseline(scores: .zero, yaw: 0, pitch: 0)

    /// Beyond this many degrees from the calibrated pose, foreshortening makes
    /// the brow scores unreliable.
    static let maximumTurn = 25.0

    func isFacingCamera(_ reading: FaceReading) -> Bool {
        abs(reading.yaw - yaw) <= Self.maximumTurn && abs(reading.pitch - pitch) <= Self.maximumTurn
    }

    /// Rescales raw scores so the relaxed face is 0 and the strongest expression is 1.
    func levels(for reading: FaceReading) -> ExpressionValues {
        var levels = ExpressionValues.zero
        for expression in Expression.allCases {
            // Capped so that a high resting score still leaves usable range.
            let rest = min(scores[expression], 0.8)
            levels[expression] = min(max((reading.scores[expression] - rest) / (1 - rest), 0), 1)
        }
        return levels
    }
}

/// Collects readings of a relaxed face into a `Baseline`.
struct Calibrator: Sendable {
    /// About four seconds at three samples per second.
    static let sampleCount = 12

    private var readings: [FaceReading] = []

    var progress: Double { Double(readings.count) / Double(Self.sampleCount) }

    /// Returns the finished baseline once enough readings have been collected.
    mutating func add(_ reading: FaceReading) -> Baseline? {
        readings.append(reading)
        guard readings.count >= Self.sampleCount else { return nil }

        // Medians, so that a blink or twitch doesn't skew the result.
        func median(_ value: (FaceReading) -> Double) -> Double {
            let sorted = readings.map(value).sorted()
            let middle = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        }
        return Baseline(
            scores: ExpressionValues(
                forehead: median(\.scores.forehead),
                frown: median(\.scores.frown),
                squint: median(\.scores.squint)
            ),
            yaw: median(\.yaw),
            pitch: median(\.pitch)
        )
    }
}
