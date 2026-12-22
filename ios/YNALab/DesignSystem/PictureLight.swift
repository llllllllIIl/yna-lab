import SwiftUI

/// The light that a picture throws around itself, only in Music and while tidying the photos.
/// A tiny copy is made once and blurred, never the picture itself.
struct PictureLight: Equatable, Sendable {
    let copy: UIImage
    /// A nearly white picture would wash out the text above it.
    let isBright: Bool

    static func make(from picture: UIImage) async -> PictureLight? {
        await Task.detached(priority: .userInitiated) {
            let side = 48
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            guard let source = picture.cgImage,
                  let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            guard let copy = context.makeImage() else { return nil }
            var sum = 0.0
            for i in stride(from: 0, to: pixels.count, by: 4) {
                sum += 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
            }
            return PictureLight(copy: UIImage(cgImage: copy), isBright: sum / Double(side * side) / 255 > 0.75)
        }.value
    }
}

/// Goes behind the picture: `.background { PictureLightView(light) }`.
struct PictureLightView: View {
    let light: PictureLight?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(_ light: PictureLight?) { self.light = light }

    var body: some View {
        if let light, !reduceTransparency {
            Image(uiImage: light.copy)
                .resizable()
                .saturation(1.4)
                .colorMultiply(Color(white: 0.85))
                .blur(radius: 48)
                .opacity(light.isBright ? 0.35 : 0.6)
                .mask {
                    EllipticalGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.4), .init(color: .clear, location: 1)],
                                       center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                }
                .padding(-85)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
