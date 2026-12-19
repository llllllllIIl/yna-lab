import Foundation
import Observation
import UIKit
import Vision

/// The user's own photo used as Claude's face. Stored only in the app's Documents folder.
@MainActor
@Observable
final class AvatarStore {
    private(set) var image: UIImage?
    private(set) var geometry: AvatarGeometry?
    private(set) var problem: String?

    private static var folder: URL { URL.documentsDirectory }
    private static var imageURL: URL { folder.appending(path: "avatar.jpg") }
    private static var geometryURL: URL { folder.appending(path: "avatar.json") }

    init() {
        if let data = try? Data(contentsOf: Self.imageURL), let img = UIImage(data: data) { image = img }
        if let data = try? Data(contentsOf: Self.geometryURL) { geometry = try? JSONDecoder().decode(AvatarGeometry.self, from: data) }
    }

    /// Finds the face, crops a square around it and remembers where the mouth is.
    func set(_ picked: UIImage) async {
        problem = nil
        let upright = picked.normalizedUp()
        guard let cg = upright.cgImage else { problem = "Immagine non valida"; return }
        let size = CGSize(width: cg.width, height: cg.height)

        let result: (CGRect, AvatarGeometry)? = await Task.detached {
            let request = VNDetectFaceLandmarksRequest()
            try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
            guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
                  let lips = face.landmarks?.outerLips?.normalizedPoints else { return nil }
            return AvatarGeometry.compute(imageSize: size, faceBox: face.boundingBox, lips: lips)
        }.value

        guard let (crop, geometry) = result, let croppedCG = cg.cropping(to: crop.integral) else {
            problem = "Non trovo un viso nella foto: prova con una foto frontale e ben illuminata."
            return
        }
        let cropped = UIImage(cgImage: croppedCG).resized(maxSide: 900)
        image = cropped
        self.geometry = geometry
        try? cropped.jpegData(compressionQuality: 0.9)?.write(to: Self.imageURL)
        try? JSONEncoder().encode(geometry).write(to: Self.geometryURL)
    }

    func remove() {
        image = nil
        geometry = nil
        try? FileManager.default.removeItem(at: Self.imageURL)
        try? FileManager.default.removeItem(at: Self.geometryURL)
    }
}

extension UIImage {
    func normalizedUp() -> UIImage {
        guard imageOrientation != .up else { return self }
        return UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }

    func resized(maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(size.width, size.height))
        guard scale < 1 else { return self }
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
