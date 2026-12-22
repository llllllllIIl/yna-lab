#if targetEnvironment(simulator)
import SwiftUI

/// The face at chosen instants, side by side, to judge it in the automatic pictures: `-open call/pc -step faces-photo`.
/// The code of the app on an iPhone does not contain this file.
enum FaceSamples {
    static var isBoard: Bool { LaunchOptions.step?.hasPrefix("faces") == true }

    /// A face drawn like a photo, with the head inclined and light from one side, read from the project on the Mac that runs the simulator.
    static let photo: UIImage? = {
        guard let step = LaunchOptions.step, step.hasSuffix("photo") else { return nil }
        let project = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardizedFileURL
        let whole = UIImage(contentsOfFile: project.appending(path: "Demo/media/content/volto-foto.jpg").path)
        return whole?.cgImage?.cropping(to: head).map { UIImage(cgImage: $0) }
    }()

    /// The part `FaceFinder` would keep.
    private static let head = CGRect(x: 160, y: 150, width: 860, height: 860)

    /// Its measures: Vision does not read faces in the simulator.
    static let photoGeometry: AvatarGeometry = {
        let side = head.width, roll: CGFloat = -6 * .pi / 180
        // The drawing was made upright, then turned around this point.
        func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: (600 + (x - 600) * cos(roll) - (y - 640) * sin(roll) - head.minX) / side,
                    y: (640 + (x - 600) * sin(roll) + (y - 640) * cos(roll) - head.minY) / side)
        }
        func eye(_ x: CGFloat) -> AvatarGeometry.Eye {
            AvatarGeometry.Eye(x: place(x, 522).x, y: place(x, 522).y, halfWidth: 52 / side, above: 28 / side, below: 17 / side)
        }
        let mouth = place(600, 754)
        return AvatarGeometry(mouthCenter: mouth, mouthWidth: 168 / side, chinY: mouth.y + 118 / side, jawWidth: 330 / side,
                              version: AvatarGeometry.currentVersion, roll: roll, lipSag: 11 / side, noseY: mouth.y - 70 / side,
                              leftEye: eye(497), rightEye: eye(703), skin: [0.78, 0.58, 0.45])
    }()

    struct Board: View {
        private let moments: [(String, FacePose, FaceRing.Mood)] = [
            ("chiusa", FacePose(), .listening),
            ("0,2", FacePose(opening: 0.2), .speaking),
            ("0,4", FacePose(opening: 0.4), .speaking),
            ("0,62", FacePose(opening: 0.62), .speaking),
            ("0,75", FacePose(opening: 0.75), .speaking),
            ("tonda", FacePose(opening: 0.5, shape: 0.9), .speaking),
            ("larga", FacePose(opening: 0.4, shape: -0.9), .speaking),
            ("a metà", FacePose(lids: 0.5), .waiting),
            ("occhi chiusi", FacePose(lids: 1), .waiting),
        ]

        var body: some View {
            LazyVGrid(columns: [GridItem(), GridItem(), GridItem()], spacing: 14) {
                ForEach(moments.indices, id: \.self) { i in
                    VStack(spacing: 0) {
                        FaceRing(radius: 41, mood: moments[i].2, level: { 0.5 }, pose: moments[i].1)
                        Text(moments[i].0).type(.note).foregroundStyle(Theme.text2)
                    }
                }
                FaceRing(radius: 17, mood: .speaking, level: { 0.5 }, pose: FacePose(opening: 0.4))
                FaceRing(radius: 41, mood: .connecting, pose: FacePose())
                FaceRing(radius: 41, mood: .problem, pose: FacePose())
            }
            .padding(.top, 8)
        }
    }
}
#endif
