import CoreML
import CoreVideo
import Foundation
import Vision
import simd

/// Reads expressions from camera frames with MediaPipe's face models, converted to Core ML
/// by scripts/convert-models.py. The steps around the models follow MediaPipe's too, so
/// that scores mean the same. Not thread-safe: use from a single queue.
final class FaceAnalyzer {
    struct ModelMissing: LocalizedError {
        var errorDescription: String? { "The face models are missing from the app." }
    }

    /// The landmarks that the expression model uses.
    private static let expressionLandmarks = [
        0, 1, 4, 5, 6, 7, 8, 10, 13, 14, 17, 21, 33, 37, 39, 40, 46, 52, 53, 54, 55, 58, 61, 63, 65, 66, 67,
        70, 78, 80, 81, 82, 84, 87, 88, 91, 93, 95, 103, 105, 107, 109, 127, 132, 133, 136, 144, 145, 146,
        148, 149, 150, 152, 153, 154, 155, 157, 158, 159, 160, 161, 162, 163, 168, 172, 173, 176, 178, 181,
        185, 191, 195, 197, 234, 246, 249, 251, 263, 267, 269, 270, 276, 282, 283, 284, 285, 288, 291, 293,
        295, 296, 297, 300, 308, 310, 311, 312, 314, 317, 318, 321, 323, 324, 332, 334, 336, 338, 356, 361,
        362, 365, 373, 374, 375, 377, 378, 379, 380, 381, 382, 384, 385, 386, 387, 388, 389, 390, 397, 398,
        400, 402, 405, 409, 415, 454, 466, 468, 469, 470, 471, 472, 473, 474, 475, 476, 477,
    ]
    /// The expression model's outputs that the app uses.
    private static let blendshapes = [
        1: "browDownLeft", 2: "browDownRight", 3: "browInnerUp", 4: "browOuterUpLeft", 5: "browOuterUpRight",
        19: "eyeSquintLeft", 20: "eyeSquintRight", 44: "mouthSmileLeft", 45: "mouthSmileRight",
    ]
    private static let minimumPresence: Float = 0.5

    private let finder: FaceFinder
    private let landmarkModel: MLModel
    private let expressionModel: MLModel
    private let cropBuffer: CVPixelBuffer
    private let points: MLMultiArray
    private var smoother = LandmarkSmoother()
    /// Where the face was in the last frame, or `nil` if it has to be found again.
    private var crop: FaceCrop?

    init(bundle: Bundle = .main) throws {
        func model(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
            guard let url = bundle.url(forResource: name, withExtension: "mlmodelc") else { throw ModelMissing() }
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            return try MLModel(contentsOf: url, configuration: configuration)
        }
        // Finding a face is rare enough that a model this small can stay on the CPU.
        finder = try FaceFinder(model: model("FaceDetector", .cpuOnly))
        landmarkModel = try model("FaceLandmarks", .cpuAndNeuralEngine)
        // Too small to be worth sending to the Neural Engine.
        expressionModel = try model("FaceExpressions", .cpuOnly)
        points = try MLMultiArray(shape: [1, 146, 2], dataType: .float32)

        cropBuffer = try FaceCrop.makeBuffer(side: 256)
    }

    /// - Parameter frame: A 32BGRA frame.
    /// - Returns: `nil` if there is no face in the frame.
    func analyze(_ frame: CVPixelBuffer, at time: TimeInterval = ProcessInfo.processInfo.systemUptime)
        throws -> FaceReading?
    {
        guard let landmarks = try trackedLandmarks(in: frame) ?? newLandmarks(in: frame) else {
            crop = nil
            smoother.reset()
            return nil
        }
        let next = FaceCrop(around: landmarks)
        crop = next

        let size = SIMD2(Float(CVPixelBufferGetWidth(frame)), Float(CVPixelBufferGetHeight(frame)))
        let smooth = smoother.smooth(landmarks, faceSize: next.faceSize, at: time)
        return FaceReading(
            blendshapes: try blendshapes(for: smooth),
            facing: HeadPose.facing(landmarks: smooth, imageSize: size) ?? SIMD3(0, 0, 1))
    }

    private func trackedLandmarks(in frame: CVPixelBuffer) throws -> [SIMD3<Float>]? {
        try crop.flatMap { try landmarks(in: frame, crop: $0) }
    }

    private func newLandmarks(in frame: CVPixelBuffer) throws -> [SIMD3<Float>]? {
        smoother.reset()
        if let found = try finder.findFace(in: frame), let landmarks = try landmarks(in: frame, crop: found) {
            return landmarks
        }
        // Vision finds small and distant faces that this misses. It isn't used
        // alone, because its framing of masked faces often fails in the landmark model.
        // It also frames faces differently, so look again with the crop the model prefers.
        return try visionFace(in: frame)
            .flatMap { try landmarks(in: frame, crop: $0) }
            .flatMap { try landmarks(in: frame, crop: FaceCrop(around: $0)) }
    }

    private func visionFace(in frame: CVPixelBuffer) throws -> FaceCrop? {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cvPixelBuffer: frame).perform([request])
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return nil }

        let size = SIMD2(Float(CVPixelBufferGetWidth(frame)), Float(CVPixelBufferGetHeight(frame)))
        // Vision's origin is at the bottom left.
        let box = face.boundingBox
        return FaceCrop(
            center: SIMD2(Float(box.midX), Float(1 - box.midY)) * size,
            faceSize: SIMD2(Float(box.width), Float(box.height)) * size,
            rotation: -(face.roll?.floatValue ?? 0))
    }

    /// The landmarks in image pixels, or `nil` if there is no face in the crop.
    private func landmarks(in frame: CVPixelBuffer, crop: FaceCrop) throws -> [SIMD3<Float>]? {
        crop.render(from: frame, to: cropBuffer)
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: cropBuffer)])
        let output = try landmarkModel.prediction(from: input)
        guard let presence = output.featureValue(for: "presence")?.multiArrayValue, presence[0].floatValue >= Self.minimumPresence,
            let values = output.featureValue(for: "landmarks")?.multiArrayValue
        else { return nil }

        return MLShapedArray<Float>(values).withUnsafeShapedBufferPointer { values, _, strides in
            (0..<478).map { index in
                let start = index * strides[0]
                let point = SIMD3(values[start], values[start + strides[1]], values[start + 2 * strides[1]]) / 256
                return SIMD3(crop.toImage(point.xy - 0.5), point.z * crop.side)
            }
        }
    }

    private func blendshapes(for landmarks: [SIMD3<Float>]) throws -> [String: Double] {
        points.withUnsafeMutableBufferPointer(ofType: Float.self) { points, strides in
            for (index, landmark) in Self.expressionLandmarks.enumerated() {
                points[index * strides[1]] = landmarks[landmark].x
                points[index * strides[1] + strides[2]] = landmarks[landmark].y
            }
        }
        let input = try MLDictionaryFeatureProvider(dictionary: ["points": MLFeatureValue(multiArray: points)])
        guard let scores = try expressionModel.prediction(from: input).featureValue(for: "scores")?.multiArrayValue
        else { return [:] }
        return Dictionary(uniqueKeysWithValues: Self.blendshapes.map { ($1, scores[$0].doubleValue) })
    }
}
