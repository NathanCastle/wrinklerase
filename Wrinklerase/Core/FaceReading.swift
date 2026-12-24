import Foundation

/// What one camera frame says about the face, before any per-user adjustment.
struct FaceReading: Equatable, Sendable {
    var scores: ExpressionValues
    /// Head rotation in degrees. Zero means facing the camera.
    var yaw: Double
    var pitch: Double
}

extension FaceReading {
    /// - Parameters:
    ///   - blendshapes: MediaPipe blendshape scores (0...1) by category name.
    ///   - transform: Column-major 4x4 matrix from the canonical face to the camera.
    init(blendshapes: [String: Double], transform: [Double]) {
        func score(_ name: String) -> Double { blendshapes[name] ?? 0 }
        func mean(_ name: String) -> Double { (score(name + "Left") + score(name + "Right")) / 2 }

        // MediaPipe reports a strongly lowered brow during a broad smile, so a
        // smile discounts the frown score. Otherwise laughing would trigger it.
        let smile = mean("mouthSmile")

        scores = ExpressionValues(
            // The maximum, so that raising a single eyebrow counts too.
            forehead: max(score("browInnerUp"), score("browOuterUpLeft"), score("browOuterUpRight")),
            frown: mean("browDown") * (1 - smile),
            squint: mean("eyeSquint")
        )

        if transform.count == 16 {
            // The third column is the direction the face is pointing.
            let (x, y, z) = (transform[8], transform[9], transform[10])
            yaw = atan2(x, z) * 180 / .pi
            pitch = atan2(-y, hypot(x, z)) * 180 / .pi
        } else {
            yaw = 0
            pitch = 0
        }
    }
}
