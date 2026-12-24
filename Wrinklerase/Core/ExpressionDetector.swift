import Foundation

struct DetectionSettings: Codable, Equatable, Sendable {
    var enabled: Set<Expression> = [.forehead]
    /// 0...1 per expression. Higher warns about subtler movements.
    var sensitivity = ExpressionValues(forehead: 0.5, frown: 0.5, squint: 0.5)
    /// How long an expression must be held before it counts. Filters out blinks
    /// and momentary twitches.
    var holdSeconds = 0.6

    /// The level (0...1 above the relaxed face) at which an expression counts.
    func threshold(for expression: Expression) -> Double {
        0.65 - 0.55 * sensitivity[expression]
    }
}

/// Turns a stream of levels into expressions that are currently being held.
struct ExpressionDetector: Sendable {
    /// Once warned, the face must relax to this fraction of the threshold before
    /// the warning clears, so it doesn't flicker around the threshold.
    private static let releaseFraction = 0.7

    private(set) var active: Set<Expression> = []
    private var raisedSince: [Expression: TimeInterval] = [:]

    /// - Parameter levels: `nil` when there is no usable face in the frame.
    /// - Returns: The expressions that became active with this sample.
    mutating func update(
        levels: ExpressionValues?, at time: TimeInterval, settings: DetectionSettings
    ) -> Set<Expression> {
        guard let levels else {
            reset()
            return []
        }

        var started: Set<Expression> = []
        for expression in Expression.allCases {
            let threshold = settings.threshold(for: expression)
            let required = active.contains(expression) ? threshold * Self.releaseFraction : threshold

            guard settings.enabled.contains(expression), levels[expression] >= required else {
                active.remove(expression)
                raisedSince[expression] = nil
                continue
            }

            let since = raisedSince[expression] ?? time
            raisedSince[expression] = since
            if time - since >= settings.holdSeconds, active.insert(expression).inserted {
                started.insert(expression)
            }
        }
        return started
    }

    mutating func reset() {
        active = []
        raisedSince = [:]
    }
}
