import Foundation

enum GridLayout: Int, CaseIterable, Identifiable {
    case single = 1
    case quad = 4
    case nine = 9

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .single: "1 路"
        case .quad: "4 路"
        case .nine: "9 路"
        }
    }

    var columnCount: Int {
        switch self {
        case .single: 1
        case .quad: 2
        case .nine: 3
        }
    }
}

enum WallPresentationStyle: String, CaseIterable, Identifiable {
    case flat
    case showcase

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flat: "平面"
        case .showcase: "180° 环绕"
        }
    }
}
