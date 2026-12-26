import Foundation
import simd

/// Works out which way a head is turned by fitting a standard head to its landmarks, the
/// same way MediaPipe does.
enum HeadPose {
    /// Landmarks that expressions barely move: index, position on the standard head in
    /// centimeters, and weight. From MediaPipe's canonical face model.
    private static let anchors: [(index: Int, position: SIMD3<Float>, weight: Float)] = [
        (4, SIMD3(0.0000, -0.4632, 7.5866), 0.07091),
        (6, SIMD3(0.0000, 2.4733, 5.7886), 0.03210),
        (10, SIMD3(0.0000, 8.2618, 4.4815), 0.00845),
        (33, SIMD3(-4.4459, 2.6640, 3.1734), 0.05872),
        (54, SIMD3(-6.2793, 6.6154, 1.4259), 0.00767),
        (67, SIMD3(-3.5240, 8.0060, 3.7292), 0.00908),
        (117, SIMD3(-5.2587, 0.9458, 2.9743), 0.00979),
        (119, SIMD3(-3.3007, 0.8616, 3.8728), 0.01457),
        (121, SIMD3(-1.8207, 1.4680, 4.2241), 0.01859),
        (127, SIMD3(-7.7431, 2.3650, -2.0052), 0.00520),
        (129, SIMD3(-1.7858, -0.9783, 4.8505), 0.12063),
        (132, SIMD3(-7.2709, -2.8909, -2.2525), 0.00556),
        (133, SIMD3(-1.8564, 2.5852, 3.7579), 0.05329),
        (136, SIMD3(-5.0853, -7.1786, 0.7147), 0.06689),
        (143, SIMD3(-6.4076, 2.2360, 1.5608), 0.01482),
        (147, SIMD3(-6.2349, -1.9444, 1.6635), 0.01426),
        (198, SIMD3(-1.2468, 0.2303, 5.6810), 0.02546),
        (205, SIMD3(-3.8329, -1.5373, 4.1377), 0.04725),
        (263, SIMD3(4.4459, 2.6640, 3.1734), 0.05872),
        (284, SIMD3(6.2793, 6.6154, 1.4259), 0.00767),
        (297, SIMD3(3.5240, 8.0060, 3.7292), 0.00908),
        (346, SIMD3(5.2587, 0.9458, 2.9743), 0.00979),
        (348, SIMD3(3.3007, 0.8616, 3.8728), 0.01457),
        (350, SIMD3(1.8207, 1.4680, 4.2241), 0.01859),
        (356, SIMD3(7.7431, 2.3650, -2.0052), 0.00520),
        (358, SIMD3(1.7858, -0.9783, 4.8505), 0.12063),
        (361, SIMD3(7.2709, -2.8909, -2.2525), 0.00556),
        (362, SIMD3(1.8564, 2.5852, 3.7579), 0.05329),
        (365, SIMD3(5.0853, -7.1786, 0.7147), 0.06689),
        (372, SIMD3(6.4076, 2.2360, 1.5608), 0.01482),
        (376, SIMD3(6.2349, -1.9444, 1.6635), 0.01426),
        (420, SIMD3(1.2468, 0.2303, 5.6810), 0.02546),
        (425, SIMD3(3.8329, -1.5373, 4.1377), 0.04725),
    ]
    /// The camera MediaPipe assumes. The real one's field of view isn't known.
    private static let verticalFieldOfView: Float = 63 * .pi / 180
    /// The face without the irises, which follow it.
    private static let faceLandmarkCount = 468

    /// The direction the face is pointing. Z points from the screen to the viewer, and Y up.
    /// - Parameter landmarks: In image pixels, with the origin at the top left.
    static func facing(landmarks: [SIMD3<Float>], imageSize: SIMD2<Float>) -> SIMD3<Float>? {
        // The image as a plane one unit in front of the camera.
        let unit = 2 * tan(verticalFieldOfView / 2) / imageSize.y
        let depth = landmarks.prefix(faceLandmarkCount).reduce(0) { $0 + $1.z } / Float(faceLandmarkCount)
        let flat = anchors.map { anchor -> SIMD3<Float> in
            let landmark = landmarks[anchor.index]
            return SIMD3(
                (landmark.x - imageSize.x / 2) * unit, (imageSize.y / 2 - landmark.y) * unit, landmark.z * unit)
        }
        /// Undoes perspective, given the size of the head in the image plane.
        func unproject(scale: Float) -> [SIMD3<Float>] {
            flat.map { point in
                let distance = (point.z - depth * unit + 1) / scale
                return SIMD3(point.x * distance, point.y * distance, -distance)
            }
        }

        // Perspective depends on the scale, and the scale on perspective, so refine it once.
        guard let first = fit(to: flat.map { SIMD3($0.x, $0.y, -$0.z) }),
            let second = fit(to: unproject(scale: first.scale)),
            let final = fit(to: unproject(scale: first.scale * second.scale))
        else { return nil }
        return final.rotation.columns.2
    }

    /// The rotation and scale that best match the standard head to `targets`.
    private static func fit(to targets: [SIMD3<Float>]) -> (rotation: simd_float3x3, scale: Float)? {
        var (total, sourceCenter, targetCenter) = (Float.zero, SIMD3<Float>.zero, SIMD3<Float>.zero)
        for (anchor, target) in zip(anchors, targets) {
            total += anchor.weight
            sourceCenter += anchor.weight * anchor.position
            targetCenter += anchor.weight * target
        }
        sourceCenter /= total
        targetCenter /= total

        var covariance = simd_float3x3()
        var spread: Float = 0
        for (anchor, target) in zip(anchors, targets) {
            let source = anchor.position - sourceCenter
            let weighted = anchor.weight * (target - targetCenter)
            covariance += simd_float3x3(source.x * weighted, source.y * weighted, source.z * weighted)
            spread += anchor.weight * simd_length_squared(source)
        }

        // The nearest rotation, by Newton's method for the polar decomposition.
        guard simd_determinant(covariance) > 0 else { return nil }
        var rotation = covariance * (1 / pow(simd_determinant(covariance), 1 / 3))
        for _ in 0..<20 { rotation = 0.5 * (rotation + rotation.inverse.transpose) }

        let product = rotation.transpose * covariance
        let scale = (product[0, 0] + product[1, 1] + product[2, 2]) / spread
        return scale.isFinite && scale > 0 ? (rotation, scale) : nil
    }
}
