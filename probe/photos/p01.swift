// PhotoItem.swift
import CoreGraphics
import Foundation

struct PhotoItem: Identifiable, Equatable, Sendable {
    enum Kind: UInt8, Sendable { case photo, live, animated, video }
    struct Traits: OptionSet, Equatable, Sendable {
        let rawValue: UInt8
        static let screenshot = Traits(rawValue: 1), screenRecording = Traits(rawValue: 2)
        static let panorama = Traits(rawValue: 4), favorite = Traits(rawValue: 8), selfie = Traits(rawValue: 16)
    }
    let id: String
    let date: Date?
    let kind: Kind
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: TimeInterval
    var traits: Traits
    let burst: String?
}
