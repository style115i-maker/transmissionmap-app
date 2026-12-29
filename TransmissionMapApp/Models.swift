import Foundation
import SwiftUI
import CoreLocation

struct ClassStats: Decodable {
    let seg: Int
    let km: Double
    let cseg: Int
    let ckm: Double
}

struct OpStats: Decodable {
    let seg: Int
    let km: Double
}

struct LineInfo: Decodable, Identifiable, Hashable {
    let n: String
    let c: String
    let v: String
    let km: Double
    let seg: Int
    let o: String?
    let lat: Double
    let lng: Double
    let z: Int
    var id: String { n + "|" + c + "|" + v }
}

struct Segment: Decodable {
    let n: String?
    let c: [[Double]]
    var coordinates: [CLLocationCoordinate2D] {
        c.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
        }
    }
}

struct PowerData: Decodable {
    let stats: [String: ClassStats]
    let excluded: [String: Int]
    let ops: [String: [String: OpStats]]
    let lines: [LineInfo]
    let data: [String: [Segment]]
    let cable: [String: [Segment]]

    static func loadBundled() -> PowerData? {
        guard let url = Bundle.main.url(forResource: "lines", withExtension: "json"),
              let raw = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PowerData.self, from: raw)
    }
}

struct VoltageClass: Identifiable {
    let key: String
    let label: String
    let sub: String
    let color: Color
    let uiColor: UIColor
    let width: CGFloat
    let free: Bool
    var id: String { key }

    static let all: [VoltageClass] = [
        VoltageClass(key: "500", label: "500kV", sub: "500kV",
                     color: Color(red: 0.878, green: 0.204, blue: 0.184),
                     uiColor: UIColor(red: 0.878, green: 0.204, blue: 0.184, alpha: 1),
                     width: 4.5, free: true),
        VoltageClass(key: "275", label: "275kV級", sub: "220・275kV（直流250含む）",
                     color: Color(red: 0.941, green: 0.490, blue: 0.0),
                     uiColor: UIColor(red: 0.941, green: 0.490, blue: 0.0, alpha: 1),
                     width: 3.5, free: true),
        VoltageClass(key: "154", label: "154kV級", sub: "110・132・154・187kVなど",
                     color: Color(red: 0.039, green: 0.616, blue: 0.431),
                     uiColor: UIColor(red: 0.039, green: 0.616, blue: 0.431, alpha: 1),
                     width: 2.5, free: false),
        VoltageClass(key: "66", label: "66kV級", sub: "66・77kV",
                     color: Color(red: 0.118, green: 0.498, blue: 0.878),
                     uiColor: UIColor(red: 0.118, green: 0.498, blue: 0.878, alpha: 1),
                     width: 1.6, free: false)
    ]

    static func byKey(_ key: String) -> VoltageClass {
        all.first { $0.key == key } ?? all[3]
    }
}
