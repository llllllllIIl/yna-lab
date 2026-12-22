import CoreGraphics
import CoreML
import Foundation
import Vision

/// Looks for a face in a photo and prepares the picture that will speak. Slow: never on the main thread.
enum FaceFinder {
    struct Finding: @unchecked Sendable {
        /// The square around the face.
        let picture: CGImage
        let geometry: AvatarGeometry
        let problem: FacePoints.Problem?
    }

    /// nil: there is no face to use.
    static func prepare(_ photo: CGImage) -> Result<Finding, NoFace> {
        guard let points = points(in: photo) else { return .failure(NoFace(problem: .noFace)) }
        if let problem = points.problem, !problem.isUsable { return .failure(NoFace(problem: problem)) }
        let crop = points.crop(in: CGSize(width: photo.width, height: photo.height)).integral
        guard var geometry = points.geometry(in: crop), let picture = photo.cropping(to: crop) else { return .failure(NoFace(problem: .noFace)) }
        refine(&geometry, with: picture)
        return .success(Finding(picture: picture, geometry: geometry, problem: points.problem))
    }

    struct NoFace: Error { let problem: FacePoints.Problem }

    /// New measures for a picture already cut by an earlier version of the app; nil when the face is not found again.
    static func measure(_ picture: CGImage) -> AvatarGeometry? {
        guard let points = points(in: picture), points.isPlausible else { return nil }
        guard var geometry = points.geometry(in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height)) else { return nil }
        refine(&geometry, with: picture)
        return geometry
    }

    private static func points(in photo: CGImage) -> FacePoints? {
        let request = VNDetectFaceLandmarksRequest()
        #if targetEnvironment(simulator)
        // The simulator has no neural engine.
        if let cpu = (try? request.supportedComputeStageDevices)?[.main]?.first(where: { if case .cpu = $0 { true } else { false } }) {
            request.setComputeDevice(cpu, for: .main)
        }
        #endif
        do {
            try VNImageRequestHandler(cgImage: photo, options: [:]).perform([request])
        } catch {
            PhoneLog.error(.photo, "face not searched", ["error": String(describing: error).prefix(200).description])
            return nil
        }
        let size = CGSize(width: photo.width, height: photo.height)
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let marks = face.landmarks else { return nil }
        // Vision counts from the bottom, the app from the top.
        func pixels(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            region?.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: size.height - $0.y) } ?? []
        }
        let box = CGRect(x: face.boundingBox.minX * size.width, y: (1 - face.boundingBox.maxY) * size.height,
                         width: face.boundingBox.width * size.width, height: face.boundingBox.height * size.height)
        return FacePoints(box: box, outerLips: pixels(marks.outerLips), innerLips: pixels(marks.innerLips),
                          eyes: [pixels(marks.leftEye), pixels(marks.rightEye)].filter { !$0.isEmpty },
                          nose: pixels(marks.nose), contour: pixels(marks.faceContour), yaw: face.yaw?.doubleValue)
    }

    /// The points of Vision are some pixels off: the real line between the lips is the darkest one near them.
    private static func refine(_ geometry: inout AvatarGeometry, with picture: CGImage) {
        guard let pixels = PixelGrid(picture, side: 512) else { return }
        geometry.skin = pixels.skin(around: geometry)
        if let seam = pixels.lipLine(near: geometry) {
            let roll = geometry.roll ?? 0
            geometry.mouthCenter.x -= sin(roll) * seam.shift
            geometry.mouthCenter.y += cos(roll) * seam.shift
            geometry.lipSag = seam.sag
        }
    }
}

/// A small copy of a picture, to read its colours.
struct PixelGrid: Sendable {
    let side: Int
    private let bytes: [UInt8]

    init?(_ picture: CGImage, side: Int) {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        self.side = side
        self.bytes = bytes
    }

    /// x and y are fractions of the picture.
    func color(_ x: CGFloat, _ y: CGFloat) -> [CGFloat] {
        let px = min(side - 1, max(0, Int(x * CGFloat(side)))), py = min(side - 1, max(0, Int(y * CGFloat(side))))
        let i = (py * side + px) * 4
        return [CGFloat(bytes[i]) / 255, CGFloat(bytes[i + 1]) / 255, CGFloat(bytes[i + 2]) / 255]
    }

    func brightness(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let c = color(x, y)
        return c[0] * 0.30 + c[1] * 0.59 + c[2] * 0.11
    }

    /// The middle colour of the points at the sides of the mouth and under it.
    func skin(around g: AvatarGeometry) -> [CGFloat] {
        let half = g.mouthWidth / 2, chin = max(0.05, g.chinY - g.mouthCenter.y), roll = g.roll ?? 0
        let places: [(CGFloat, CGFloat)] = [(-1.35, 0), (1.35, 0), (-1.2, -0.25), (1.2, -0.25), (-0.4, 0.62), (0, 0.62), (0.4, 0.62)]
        let colors = places.map { place -> [CGFloat] in
            let u = place.0 * half, v = place.1 * chin
            return color(g.mouthCenter.x + u * cos(roll) - v * sin(roll), g.mouthCenter.y + u * sin(roll) + v * cos(roll))
        }
        return (0..<3).map { i in colors.map { $0[i] }.sorted()[colors.count / 2] }
    }

    /// Looks for the darkest line near the lips: how far it is from the measured centre, and how much it dips in the middle.
    func lipLine(near g: AvatarGeometry) -> (shift: CGFloat, sag: CGFloat)? {
        let half = g.mouthWidth / 2, roll = g.roll ?? 0, sag = g.lipSag ?? 0
        let reach = g.mouthWidth * 0.17, step = 0.5 / CGFloat(side)
        guard half > 0.02 else { return nil }
        // For each column the height of the darkest point, compared with a parabola of the measured dip.
        var found: [(bend: CGFloat, height: CGFloat)] = []
        for i in -6...6 {
            let s = CGFloat(i) * 0.11
            let bend = 1 - s * s
            let offsets = Array(stride(from: -reach, through: reach, by: step))
            let column = offsets.map { v -> CGFloat in
                let height = sag * bend + v, u = s * half
                let x = g.mouthCenter.x + u * cos(roll) - height * sin(roll), y = g.mouthCenter.y + u * sin(roll) + height * cos(roll)
                return (brightness(x, y) + brightness(x, y + step) + brightness(x, y - step)) / 3
            }
            // Far from where it should be a point must be darker to win.
            func cost(_ i: Int) -> CGFloat { column[i] + 0.06 * abs(offsets[i]) / reach }
            guard let darkest = column.indices.min(by: { cost($0) < cost($1) }) else { continue }
            // The line is some pixels thick: its middle.
            var top = darkest, bottom = darkest
            while top > 0, column[top - 1] < column[darkest] + 0.03 { top -= 1 }
            while bottom < column.count - 1, column[bottom + 1] < column[darkest] + 0.03 { bottom += 1 }
            found.append((bend, sag * bend + (offsets[top] + offsets[bottom]) / 2))
        }
        // The straight line height = shift + sag * bend that fits best, without the columns that found something else.
        guard let first = Self.fit(found) else { return nil }
        let good = found.filter { abs($0.height - first.shift - first.sag * $0.bend) < g.mouthWidth * 0.05 }
        guard good.count >= 8, let line = Self.fit(good) else { return nil }
        let limit = g.mouthWidth * 0.3
        guard abs(line.shift) < limit, abs(line.sag) < limit else { return nil }
        return line
    }

    private static func fit(_ points: [(bend: CGFloat, height: CGFloat)]) -> (shift: CGFloat, sag: CGFloat)? {
        let n = CGFloat(points.count)
        guard n >= 3 else { return nil }
        let mx = points.map { $0.bend }.reduce(0, +) / n, my = points.map { $0.height }.reduce(0, +) / n
        let sxx = points.map { ($0.bend - mx) * ($0.bend - mx) }.reduce(0, +)
        let sxy = points.map { ($0.bend - mx) * ($0.height - my) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let sag = sxy / sxx
        return (my - sag * mx, sag)
    }
}
