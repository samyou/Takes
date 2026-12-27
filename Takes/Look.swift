import AVFoundation
import CoreImage

/// How the picture is adjusted. Zero everywhere is the camera's own picture.
struct Look: Codable, Equatable {
    var brightness = 0.0    // these four go from -1 to 1
    var contrast = 0.0
    var saturation = 0.0
    var warmth = 0.0
    var sharpness = 0.0     // 0 to 1

    var isNeutral: Bool { self == Look() }

    private static let key = "look"
    static var saved: Look {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Look.self, from: $0) } ?? Look()
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Applies a `Look` to camera frames. Use it from one queue only.
final class Adjuster {
    /// No color management: the sliders act on the picture as it is seen, and black stays black.
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero

    /// A new frame with the same time and format, or nil if it couldn't be made.
    func apply(_ look: Look, to buffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let source = buffer.imageBuffer, let made = emptyCopy(of: source) else { return nil }
        let image = Self.filter(CIImage(cvPixelBuffer: source, options: [.colorSpace: NSNull()]), look)
        context.render(image, to: made, bounds: image.extent, colorSpace: nil)
        guard let format = try? CMVideoFormatDescription(imageBuffer: made) else { return nil }
        let time = CMSampleTimingInfo(duration: buffer.duration, presentationTimeStamp: buffer.presentationTimeStamp, decodeTimeStamp: .invalid)
        return try? CMSampleBuffer(imageBuffer: made, formatDescription: format, sampleTiming: time)
    }

    private static func filter(_ source: CIImage, _ look: Look) -> CIImage {
        var image = source
        if look.warmth != 0 {
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + 0.2 * look.warmth, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.2 * look.warmth, w: 0),
            ])
        }
        if look.brightness != 0 {       // a curve, so it doesn't wash out black or white
            image = image.applyingFilter("CIColorClamp")
                .applyingFilter("CIGammaAdjust", parameters: ["inputPower": pow(2, -look.brightness)])
        }
        if look.contrast != 0 || look.saturation != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + 0.5 * look.contrast, kCIInputSaturationKey: 1 + look.saturation, kCIInputBrightnessKey: 0,
            ])
        }
        if look.sharpness > 0 {
            image = image.clampedToExtent()
                .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 1.5 * look.sharpness, kCIInputRadiusKey: 2])
        }
        return image.cropped(to: source.extent)
    }

    private func emptyCopy(of source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        let size = CGSize(width: width, height: height)
        if pool == nil || poolSize != size {
            pool = nil
            poolSize = size
            CVPixelBufferPoolCreate(nil, nil, [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true,
            ] as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        if let made { CVBufferPropagateAttachments(source, made) }      // the same color tags, so colors match
        return made
    }
}
