import ImageIO
import Observation
import SwiftUI
import UIKit

/// A picture that can speak: the user's photo or the drawn portrait.
struct Face: Equatable, Sendable {
    let image: UIImage
    /// nil: it is not known where the mouth is, and it stays still.
    let geometry: AvatarGeometry?

    static let drawn = Face(image: UIImage(named: "Faces/portrait") ?? UIImage(), geometry: .drawn)
}

/// The face Claude has in a call. The user's photo stays in the app's Documents folder and goes nowhere else.
@MainActor
@Observable
final class AvatarStore {
    /// The user's own photo, cut around the face; nil when Claude has the drawn portrait.
    private(set) var image: UIImage?
    private(set) var geometry: AvatarGeometry?
    var movesMouth: Bool {
        didSet { UserDefaults.standard.set(movesMouth, forKey: Self.mouthKey) }
    }

    var face: Face {
        let face = image.map { Face(image: $0, geometry: geometry) } ?? .drawn
        return movesMouth ? face : Face(image: face.image, geometry: face.geometry?.withStillMouth)
    }

    private static let mouthKey = "faceMovesMouth"
    private static var folder: URL { URL.documentsDirectory }
    private static var imageURL: URL { folder.appending(path: "avatar.jpg") }
    private static var geometryURL: URL { folder.appending(path: "avatar.json") }

    init() {
        movesMouth = UserDefaults.standard.object(forKey: Self.mouthKey) as? Bool ?? true
        if let data = try? Data(contentsOf: Self.imageURL), let photo = UIImage(data: data) { image = photo }
        if let data = try? Data(contentsOf: Self.geometryURL) { geometry = try? JSONDecoder().decode(AvatarGeometry.self, from: data) }
        #if targetEnvironment(simulator)
        if let sample = FaceSamples.photo { image = sample; geometry = FaceSamples.photoGeometry }
        #endif
        if let image, geometry?.needsUpdate ?? true { measureAgain(image) }
        TalkingFace.warmUp()
    }

    /// What was found in a photo the user has just chosen.
    enum Look: Sendable {
        case good(Face)
        /// It can be used, but without moving the mouth.
        case doubtful(FacePoints.Problem, Face)
        case refused(FacePoints.Problem)
    }

    /// Finds the face, cuts a square around it and measures it. Nothing is kept until `use`.
    func look(at photo: Data) async -> Look {
        await Task.detached(priority: .userInitiated) {
            guard let upright = Self.upright(photo) else { return .refused(.noFace) }
            switch FaceFinder.prepare(upright) {
            case .failure(let error): return .refused(error.problem)
            case .success(let finding):
                let face = Face(image: UIImage(cgImage: finding.picture).resized(maxSide: 900), geometry: finding.geometry)
                return finding.problem.map { .doubtful($0, face) } ?? .good(face)
            }
        }.value
    }

    func use(_ face: Face) {
        image = face.image
        geometry = face.geometry
        try? face.image.jpegData(compressionQuality: 0.9)?.write(to: Self.imageURL, options: .atomic)
        save(face.geometry)
    }

    /// Back to the drawn portrait.
    func remove() {
        image = nil
        geometry = nil
        try? FileManager.default.removeItem(at: Self.imageURL)
        try? FileManager.default.removeItem(at: Self.geometryURL)
    }

    /// Photos chosen with version 1 lack the new measures: they are taken once, from the picture already on the phone.
    private func measureAgain(_ photo: UIImage) {
        guard let picture = photo.cgImage else { return }
        let old = geometry
        Task {
            var measured = await Task.detached(priority: .utility) { FaceFinder.measure(picture) }.value ?? old
            measured?.version = AvatarGeometry.currentVersion
            guard let measured, image === photo else { return }
            geometry = measured
            if !LaunchOptions.demo { save(measured) }
        }
    }

    private func save(_ geometry: AvatarGeometry?) {
        guard let geometry, let data = try? JSONEncoder().encode(geometry) else { return }
        try? data.write(to: Self.geometryURL, options: .atomic)
    }

    /// Turned the right way and not larger than what is needed to find a face.
    private nonisolated static func upright(_ photo: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension AvatarGeometry {
    /// The same face, that only breathes and blinks.
    var withStillMouth: AvatarGeometry {
        var still = self
        still.mouthWidth = 0
        return still
    }
}

extension UIImage {
    func resized(maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(size.width, size.height))
        guard scale < 1 else { return self }
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
