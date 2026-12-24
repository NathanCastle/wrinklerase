import CoreVideo
import Foundation
import Testing

private func reading(
    forehead: Double = 0, frown: Double = 0, squint: Double = 0, yaw: Double = 0, pitch: Double = 0
) -> FaceReading {
    FaceReading(
        scores: ExpressionValues(forehead: forehead, frown: frown, squint: squint), yaw: yaw, pitch: pitch)
}

struct FaceReadingTests {
    @Test func oneRaisedEyebrowCounts() {
        let face = FaceReading(blendshapes: ["browOuterUpLeft": 0.9], transform: [])
        #expect(face.scores.forehead == 0.9)
    }

    @Test func smilingIsNotFrowning() {
        // Scores MediaPipe gives for a relaxed-brow portrait with a broad smile.
        let brows = ["browDownLeft": 0.84, "browDownRight": 0.82]
        let smiling = FaceReading(
            blendshapes: brows.merging(["mouthSmileLeft": 0.96, "mouthSmileRight": 0.93]) { $1 }, transform: [])
        let frowning = FaceReading(blendshapes: brows, transform: [])
        #expect(smiling.scores.frown < 0.1)
        #expect(frowning.scores.frown > 0.8)
    }

    @Test func headPoseComesFromTheTransform() {
        let angle = 30.0 * .pi / 180
        // Column-major rotation about the vertical axis.
        let turned: [Double] = [
            cos(angle), 0, -sin(angle), 0, 0, 1, 0, 0, sin(angle), 0, cos(angle), 0, 0, 0, 0, 1,
        ]
        let face = FaceReading(blendshapes: [:], transform: turned)
        #expect(abs(face.yaw - 30) < 0.001)
        #expect(abs(face.pitch) < 0.001)
    }
}

struct CalibrationTests {
    @Test func medianIgnoresABlink() throws {
        var calibrator = Calibrator()
        var baseline: Baseline?
        for index in 0..<Calibrator.sampleCount {
            #expect(baseline == nil)
            baseline = calibrator.add(reading(forehead: 0.2, squint: index == 3 ? 0.9 : 0.4, pitch: 10))
        }
        let result = try #require(baseline)
        #expect(result.scores == ExpressionValues(forehead: 0.2, frown: 0, squint: 0.4))
        #expect(result.pitch == 10)
    }

    @Test func levelsAreRelativeToTheRelaxedFace() {
        let baseline = Baseline(
            scores: ExpressionValues(forehead: 0.4, frown: 0, squint: 0.95), yaw: 0, pitch: 0)
        #expect(baseline.levels(for: reading(forehead: 0.4)).forehead == 0)
        #expect(baseline.levels(for: reading(forehead: 0.1)).forehead == 0)
        #expect(abs(baseline.levels(for: reading(forehead: 0.7)).forehead - 0.5) < 0.001)
        #expect(baseline.levels(for: reading(forehead: 1, squint: 1)).squint == 1)
    }

    @Test func turnIsMeasuredFromTheCalibratedPose() {
        let baseline = Baseline(scores: .zero, yaw: 20, pitch: 0)
        #expect(baseline.isFacingCamera(reading(yaw: 40)))
        #expect(!baseline.isFacingCamera(reading(yaw: -10)))
    }
}

struct ExpressionDetectorTests {
    private let raised = ExpressionValues(forehead: 0.9, frown: 0.9, squint: 0.9)

    @Test func warnsOnceAfterTheHoldTime() {
        var detector = ExpressionDetector()
        let settings = DetectionSettings()
        #expect(detector.update(levels: raised, at: 0, settings: settings).isEmpty)
        #expect(detector.update(levels: raised, at: 0.33, settings: settings).isEmpty)
        #expect(detector.update(levels: raised, at: 0.67, settings: settings) == [.forehead])
        #expect(detector.update(levels: raised, at: 1, settings: settings).isEmpty)
        #expect(detector.active == [.forehead])
    }

    @Test func briefMovementsAreIgnored() {
        var detector = ExpressionDetector()
        let settings = DetectionSettings()
        for index in 0..<20 {
            let levels = index.isMultiple(of: 2) ? raised : .zero
            #expect(detector.update(levels: levels, at: Double(index) / 3, settings: settings).isEmpty)
        }
    }

    @Test func clearsOnlyWhenTheFaceRelaxes() {
        var detector = ExpressionDetector()
        var settings = DetectionSettings()
        settings.holdSeconds = 0
        let threshold = settings.threshold(for: .forehead)
        _ = detector.update(levels: raised, at: 0, settings: settings)

        let slightlyBelow = ExpressionValues(forehead: threshold * 0.9, frown: 0, squint: 0)
        _ = detector.update(levels: slightlyBelow, at: 1, settings: settings)
        #expect(detector.active == [.forehead])

        _ = detector.update(levels: .zero, at: 2, settings: settings)
        #expect(detector.active.isEmpty)
        #expect(detector.update(levels: slightlyBelow, at: 3, settings: settings).isEmpty)
    }

    @Test func losingTheFaceOrDisablingClearsTheWarning() {
        var detector = ExpressionDetector()
        var settings = DetectionSettings()
        settings.holdSeconds = 0
        _ = detector.update(levels: raised, at: 0, settings: settings)
        _ = detector.update(levels: nil, at: 1, settings: settings)
        #expect(detector.active.isEmpty)

        _ = detector.update(levels: raised, at: 2, settings: settings)
        settings.enabled = [.squint]
        #expect(detector.update(levels: raised, at: 3, settings: settings) == [.squint])
        #expect(detector.active == [.squint])
    }
}

private final class BundleToken {}

struct FaceAnalyzerTests {
    @Test func bundledModelLoadsAndFindsNoFaceInABlankFrame() throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &buffer)
        let frame = try #require(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        memset(CVPixelBufferGetBaseAddress(frame), 0x80, CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame, [])

        let analyzer = try FaceAnalyzer(bundle: Bundle(for: BundleToken.self))
        #expect(try analyzer.analyze(frame) == nil)
        #expect(try analyzer.analyze(frame) == nil)
    }
}
