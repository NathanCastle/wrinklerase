import CoreVideo
import Foundation
import MediaPipeTasksVision

/// Wraps MediaPipe's face landmarker. Not thread-safe: use from a single queue.
final class FaceAnalyzer {
    struct ModelMissing: LocalizedError {
        var errorDescription: String? { "The face landmark model is missing from the app." }
    }

    private let landmarker: FaceLandmarker
    private var lastTimestamp = 0

    init(bundle: Bundle = .main) throws {
        guard let model = bundle.path(forResource: "face_landmarker", ofType: "task") else {
            throw ModelMissing()
        }
        var options = FaceLandmarkerOptions()
        options.baseOptions.modelAssetPath = model
        options.runningMode = .video
        options.numFaces = 1
        options.outputFaceBlendshapes = true
        options.outputFacialTransformationMatrixes = true
        landmarker = try FaceLandmarker(options: options)
    }

    /// - Parameter pixelBuffer: A 32BGRA frame.
    /// - Returns: `nil` if there is no face in the frame.
    func analyze(_ pixelBuffer: CVPixelBuffer) throws -> FaceReading? {
        // MediaPipe requires strictly increasing timestamps.
        let now = Int(ProcessInfo.processInfo.systemUptime * 1000)
        lastTimestamp = max(now, lastTimestamp + 1)

        let result = try landmarker.detect(
            videoFrame: MPImage(pixelBuffer: pixelBuffer),
            timestampInMilliseconds: lastTimestamp
        )
        guard let face = result.faceBlendshapes.first else { return nil }

        var blendshapes: [String: Double] = [:]
        for category in face.categories {
            if let name = category.categoryName { blendshapes[name] = Double(category.score) }
        }
        let transform = result.facialTransformationMatrixes.first?.data.map(Double.init) ?? []
        return FaceReading(blendshapes: blendshapes, transform: transform)
    }
}
