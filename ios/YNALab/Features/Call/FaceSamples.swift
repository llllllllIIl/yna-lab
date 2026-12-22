#if targetEnvironment(simulator)
import SwiftUI

/// The face at chosen instants, side by side, to judge it in the automatic pictures: `-open call/pc -step faces-photo`.
/// The code of the app on an iPhone does not contain this file.
enum FaceSamples {
    static var isBoard: Bool { LaunchOptions.step?.hasPrefix("faces") == true }

    /// A face drawn like a photo, with the head inclined and light from one side, read from the project on the Mac that runs the simulator.
    static let photo: UIImage? = {
        guard let step = LaunchOptions.step, step.hasSuffix("-photo") else { return nil }
        let project = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardizedFileURL
        return UIImage(contentsOfFile: project.appending(path: "Demo/media/content/volto-foto.jpg").path)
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
