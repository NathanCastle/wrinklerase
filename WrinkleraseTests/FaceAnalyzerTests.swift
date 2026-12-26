import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Testing

private final class BundleToken {}

struct FaceAnalyzerTests {
    private let analyzer: FaceAnalyzer

    init() throws { analyzer = try FaceAnalyzer(bundle: Bundle(for: BundleToken.self)) }

    @Test func findsNoFaceInABlankFrame() throws {
        #expect(try analyzer.analyze(frame()) == nil)
        #expect(try analyzer.analyze(frame()) == nil)
    }

    /// The expected scores are what MediaPipe itself gives for these pictures.
    @Test(arguments: [
        ("fig-forehead", ExpressionValues(forehead: 0.758, frown: 0, squint: 0.128)),
        ("wired", ExpressionValues(forehead: 0.001, frown: 0.478, squint: 0.492)),
    ])
    func matchesMediaPipe(picture: String, expected: ExpressionValues) throws {
        let picture = try frame(showing: picture)
        var reading: FaceReading?
        for index in 0..<35 { reading = try analyzer.analyze(picture, at: Double(index) / 3) }
        let face = try #require(reading)
        for expression in Expression.allCases {
            #expect(abs(face.scores[expression] - expected[expression]) < 0.06, "\(expression)")
        }
        #expect(abs(face.yaw) < 3)
        #expect(abs(face.pitch) < 6)
    }

    @Test func followsAFaceThatMovesOrLeaves() throws {
        #expect(try analyzer.analyze(frame(showing: "wired"), at: 0) != nil)
        #expect(try analyzer.analyze(frame(showing: "wired", shift: 60, tilt: 15), at: 0.3) != nil)
        #expect(try analyzer.analyze(frame(), at: 0.6) == nil)
        #expect(try analyzer.analyze(frame(showing: "wired", shift: -300), at: 0.9) != nil)
    }

    /// Small, because that is when masked faces were missed when only Vision looked for them.
    @Test func findsAFaceWearingAMask() throws {
        #expect(try analyzer.analyze(frame(showing: "fig-11s", scale: 0.5, mask: true)) != nil)
    }

    @Test func findsASmallFace() throws {
        #expect(try analyzer.analyze(frame(showing: "wired", scale: 0.4)) != nil)
    }

    /// A gray frame, with a picture from the website in the middle.
    /// - Parameter mask: Draws a mask, placed to fit fig-11s.
    private func frame(
        showing name: String? = nil, shift: Double = 0, tilt: Double = 0, scale: Double = 1, mask: Bool = false
    ) throws -> CVPixelBuffer {
        let (width, height) = (1920, 1080)
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
        let frame = try #require(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let context = try #require(
            CGContext(
                data: CVPixelBufferGetBaseAddress(frame), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(frame), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let name else { return frame }

        let assets = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../docs/assets")
        let source = try #require(CGImageSourceCreateWithURL(assets.appending(path: "\(name).jpg") as CFURL, nil))
        let picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let size = CGSize(width: 864 * picture.width / picture.height, height: 864)
        context.translateBy(x: Double(width) / 2 + shift, y: Double(height) / 2)
        context.rotate(by: tilt * .pi / 180)
        context.scaleBy(x: scale, y: scale)
        context.draw(picture, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        if mask {
            let outline = [
                (-0.01, -0.11), (-0.03, -0.11), (-0.27, -0.26), (-0.25, -0.41), (-0.19, -0.49), (-0.01, -0.55),
                (0.17, -0.49), (0.24, -0.41), (0.26, -0.26), (0.02, -0.11),
            ]
            context.setFillColor(gray: 0.93, alpha: 1)
            context.addLines(between: outline.map { CGPoint(x: $0 * size.height, y: $1 * size.height) })
            context.fillPath()
        }
        return frame
    }
}

struct LandmarkSmootherTests {
    @Test func passesMovementButNotJitter() {
        var smoother = LandmarkSmoother()
        _ = smoother.smooth([SIMD3(0, 0, 0)], faceSize: 100, at: 0)
        // A jump, such as a turning head, comes through almost at once.
        let moved = smoother.smooth([SIMD3(50, 0, 0)], faceSize: 100, at: 0.33)
        #expect(moved[0].x > 45)
        // Jitter doesn't.
        smoother.reset()
        _ = smoother.smooth([SIMD3(0, 0, 0)], faceSize: 100, at: 0)
        let jittered = smoother.smooth([SIMD3(0.1, 0, 0)], faceSize: 100, at: 0.33)
        #expect(jittered[0].x < 0.05)
    }
}
