import Foundation

/// Steadies landmarks between frames: heavily while they are still, barely while they
/// move. A one euro filter (https://gery.casiez.net/1euro/) with MediaPipe's settings.
struct LandmarkSmoother: Sendable {
    private static let minimumCutoff: Float = 0.05
    private static let speedInfluence: Float = 80
    private static let speedCutoff: Float = 1

    private struct State {
        var time: TimeInterval
        var raw: [SIMD3<Float>]
        var smooth: [SIMD3<Float>]
        var speed: [SIMD3<Float>]
    }
    private var state: State?

    mutating func reset() { state = nil }

    /// - Parameter faceSize: Makes speed relative to the face, whatever its distance.
    mutating func smooth(_ landmarks: [SIMD3<Float>], faceSize: Float, at time: TimeInterval) -> [SIMD3<Float>] {
        guard var state, time > state.time, state.raw.count == landmarks.count, faceSize > 0 else {
            state = State(
                time: time, raw: landmarks, smooth: landmarks,
                speed: Array(repeating: .zero, count: landmarks.count))
            return landmarks
        }
        let elapsed = Float(time - state.time)
        func weight(_ cutoff: SIMD3<Float>) -> SIMD3<Float> { 1 / (1 + 1 / (2 * .pi * elapsed * cutoff)) }

        let speedWeight = weight(SIMD3(repeating: Self.speedCutoff))
        for index in landmarks.indices {
            let speed = (landmarks[index] - state.raw[index]) / (faceSize * elapsed)
            state.speed[index] += speedWeight * (speed - state.speed[index])
            let magnitude = state.speed[index].replacing(with: -state.speed[index], where: state.speed[index] .< 0)
            let cutoff = Self.minimumCutoff + Self.speedInfluence * magnitude
            state.smooth[index] += weight(cutoff) * (landmarks[index] - state.smooth[index])
        }
        state.time = time
        state.raw = landmarks
        self.state = state
        return state.smooth
    }
}
