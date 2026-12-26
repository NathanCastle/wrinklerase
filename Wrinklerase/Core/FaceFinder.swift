import CoreML
import CoreVideo
import simd

/// Finds a face anywhere in a frame, so that its landmarks can be located. Follows the
/// steps MediaPipe takes around the same model.
struct FaceFinder {
    /// A possible face. Positions are in pixels of the model's input.
    private struct Candidate {
        var score: Float
        var center: SIMD2<Float>
        var size: SIMD2<Float>
        var leftEye: SIMD2<Float>
        var rightEye: SIMD2<Float>

        func overlap(with other: Candidate) -> Float {
            let low = simd_max(center - size / 2, other.center - other.size / 2)
            let high = simd_min(center + size / 2, other.center + other.size / 2)
            let shared = simd_max(high - low, .zero)
            let intersection = shared.x * shared.y
            let union = size.x * size.y + other.size.x * other.size.y - intersection
            return union > 0 ? intersection / union : 0
        }
    }

    private static let inputSide = 128
    private static let minimumScore: Float = 0.5
    /// Candidates that overlap the best one by this much are the same face.
    private static let minimumOverlap: Float = 0.3
    /// Where each candidate's position is measured from: the centers of the cells of a
    /// 16x16 grid with 2 candidates per cell, then of an 8x8 grid with 6.
    private static let anchors: [SIMD2<Float>] = [(16, 2), (8, 6)].flatMap { cells, candidates in
        (0..<cells * cells * candidates).map { index in
            let cell = index / candidates
            return (SIMD2(Float(cell % cells), Float(cell / cells)) + 0.5) * Float(inputSide / cells)
        }
    }

    private let model: MLModel
    private let input: CVPixelBuffer

    init(model: MLModel) throws {
        self.model = model
        input = try FaceCrop.makeBuffer(side: Self.inputSide)
    }

    /// - Parameter frame: A 32BGRA frame.
    /// - Returns: The area around the clearest face, or `nil` if there is none.
    func findFace(in frame: CVPixelBuffer) throws -> FaceCrop? {
        let image = FaceCrop(
            wholeImage: SIMD2(Float(CVPixelBufferGetWidth(frame)), Float(CVPixelBufferGetHeight(frame))))
        image.render(from: frame, to: input, surroundings: .black)
        let output = try model.prediction(
            from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)]))
        guard let boxes = output.featureValue(for: "boxes")?.multiArrayValue,
            let scores = output.featureValue(for: "scores")?.multiArrayValue
        else { return nil }

        let candidates = candidates(boxes: boxes, scores: scores)
        guard let best = candidates.max(by: { $0.score < $1.score }) else { return nil }

        // Average the candidates for this face, which is steadier than using only the best.
        let same = candidates.filter { $0.overlap(with: best) > Self.minimumOverlap }
        let total = same.reduce(0) { $0 + $1.score }
        func average(_ value: (Candidate) -> SIMD2<Float>) -> SIMD2<Float> {
            same.reduce(.zero) { $0 + value($1) * $1.score } / total
        }
        let side = Float(Self.inputSide)
        let eyes = average(\.rightEye) - average(\.leftEye)
        return FaceCrop(
            center: image.toImage(average(\.center) / side - 0.5),
            faceSize: average(\.size) / side * image.side,
            rotation: atan2(eyes.y, eyes.x))
    }

    private func candidates(boxes: MLMultiArray, scores: MLMultiArray) -> [Candidate] {
        let scores = MLShapedArray<Float>(scores).scalars
        guard scores.contains(where: { $0 >= Self.minimumScore }) else { return [] }
        // Each row is the box's center and size, then six points, starting with the eyes.
        let boxes = MLShapedArray<Float>(boxes).scalars
        return Self.anchors.enumerated().compactMap { index, anchor in
            guard scores[index] >= Self.minimumScore else { return nil }
            func pair(_ position: Int) -> SIMD2<Float> {
                SIMD2(boxes[index * 16 + position], boxes[index * 16 + position + 1])
            }
            return Candidate(
                score: scores[index], center: anchor + pair(0), size: pair(2),
                leftEye: anchor + pair(4), rightEye: anchor + pair(6))
        }
    }
}
