/// A wrinkle-forming expression the app can warn about.
enum Expression: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Raised eyebrows (frontalis): horizontal forehead lines.
    case forehead
    /// Frowning (corrugator/procerus): vertical "11s" between the brows.
    case frown
    /// Squinting (orbicularis oculi): crow's feet.
    case squint

    var id: Self { self }

    var title: String {
        switch self {
        case .forehead: "Forehead lines"
        case .frown: "11s"
        case .squint: "Crow’s feet"
        }
    }

    var cause: String {
        switch self {
        case .forehead: "Raised eyebrows"
        case .frown: "Frowning"
        case .squint: "Squinting"
        }
    }

    var warning: String {
        switch self {
        case .forehead: "Relax your forehead"
        case .frown: "Unfurrow your brow"
        case .squint: "Relax your eyes"
        }
    }
}

/// One value per expression.
struct ExpressionValues: Codable, Equatable, Sendable {
    var forehead: Double
    var frown: Double
    var squint: Double

    subscript(expression: Expression) -> Double {
        get {
            switch expression {
            case .forehead: forehead
            case .frown: frown
            case .squint: squint
            }
        }
        set {
            switch expression {
            case .forehead: forehead = newValue
            case .frown: frown = newValue
            case .squint: squint = newValue
            }
        }
    }

    static let zero = ExpressionValues(forehead: 0, frown: 0, squint: 0)
}
