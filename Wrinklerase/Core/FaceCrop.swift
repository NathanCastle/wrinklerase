import CoreVideo
import Foundation
import simd

/// A rotated square around a face, in image pixels with the origin at the top left.
struct FaceCrop: Equatable, Sendable {
    var center: SIMD2<Float>
    var side: Float
    /// Clockwise tilt of the head, in radians.
    var rotation: Float
    /// The average of the face's width and height.
    var faceSize: Float

    /// How much bigger the crop is than the face in it, as the landmark model expects.
    private static let margin: Float = 1.5

    init(center: SIMD2<Float>, faceSize: SIMD2<Float>, rotation: Float) {
        self.center = center
        side = faceSize.max() * Self.margin
        self.rotation = rotation
        self.faceSize = (faceSize.x + faceSize.y) / 2
    }

    /// All of an image, in the middle of the square.
    init(wholeImage size: SIMD2<Float>) {
        center = size / 2
        side = size.max()
        rotation = 0
        faceSize = side
    }

    /// The crop to use for the next frame, from the landmarks found in this one.
    init(around landmarks: [SIMD3<Float>]) {
        var low = SIMD2<Float>(repeating: .infinity)
        var high = -low
        for landmark in landmarks {
            low = simd_min(low, landmark.xy)
            high = simd_max(high, landmark.xy)
        }
        // The outer corners of the eyes.
        let eyes = landmarks[263].xy - landmarks[33].xy
        self.init(center: (low + high) / 2, faceSize: high - low, rotation: atan2(eyes.y, eyes.x))
    }

    /// A square buffer that `render` can fill and Core ML can read.
    static func makeBuffer(side: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, attributes, &buffer)
        guard let buffer else { throw CocoaError(.featureUnsupported) }
        return buffer
    }

    /// Maps a point relative to the crop's center, where the crop is 1 wide, to the image.
    func toImage(_ point: SIMD2<Float>) -> SIMD2<Float> {
        center + side * (point.x * SIMD2(cos(rotation), sin(rotation)) + point.y * SIMD2(-sin(rotation), cos(rotation)))
    }

    enum Surroundings { case black, repeatedEdge }

    /// Fills `output` with this part of `image`, turned upright. Both are 32BGRA.
    /// - Parameter surroundings: What to show outside the image.
    func render(from image: CVPixelBuffer, to output: CVPixelBuffer, surroundings: Surroundings = .repeatedEdge) {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        CVPixelBufferLockBaseAddress(output, [])
        defer {
            CVPixelBufferUnlockBaseAddress(output, [])
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
        }
        guard let source = CVPixelBufferGetBaseAddress(image), let target = CVPixelBufferGetBaseAddress(output)
        else { return }
        let (sourceStride, targetStride) = (CVPixelBufferGetBytesPerRow(image), CVPixelBufferGetBytesPerRow(output))
        let (width, height) = (CVPixelBufferGetWidth(output), CVPixelBufferGetHeight(output))
        let limit = SIMD2(Int32(CVPixelBufferGetWidth(image) - 1), Int32(CVPixelBufferGetHeight(image) - 1))

        func pixel(_ position: SIMD2<Int32>) -> SIMD4<Float> {
            let inside = simd_clamp(position, .zero, limit)
            if surroundings == .black, inside != position { return .zero }
            let address = source + Int(inside.y) * sourceStride + Int(inside.x) * 4
            return SIMD4<Float>(address.loadUnaligned(as: SIMD4<UInt8>.self))
        }

        let origin = toImage(SIMD2(0.5 / Float(width) - 0.5, 0.5 / Float(height) - 0.5)) - 0.5
        let right = side / Float(width) * SIMD2(cos(rotation), sin(rotation))
        let down = side / Float(height) * SIMD2(-sin(rotation), cos(rotation))
        for y in 0..<height {
            let row = target + y * targetStride
            for x in 0..<width {
                let position = origin + Float(x) * right + Float(y) * down
                let corner = floor(position)
                let blend = position - corner
                // Clamped first, because converting an out-of-range number would trap.
                let index = SIMD2<Int32>(simd_clamp(corner, SIMD2(repeating: -2), SIMD2<Float>(limit) + 2))
                let top = simd_mix(pixel(index), pixel(index &+ SIMD2(1, 0)), SIMD4(repeating: blend.x))
                let bottom = simd_mix(pixel(index &+ SIMD2(0, 1)), pixel(index &+ 1), SIMD4(repeating: blend.x))
                let color = simd_mix(top, bottom, SIMD4(repeating: blend.y))
                row.storeBytes(of: SIMD4<UInt8>(color + 0.5), toByteOffset: x * 4, as: SIMD4<UInt8>.self)
            }
        }
    }
}

extension SIMD3 {
    var xy: SIMD2<Scalar> { SIMD2(x, y) }
}
