import SwiftUI

// MARK: - Round 6 IA redesign
//
// Case order now follows the frequency-based mental model from
// REFACTOR_SUMMARY.md 第六轮 (highest-frequency actions first):
// 现在(map/status) → 车控(control) → 充电(charge) → 车辆(archive/health/
// service/参数) → 出行(trips) → 我的(account/settings, lowest frequency).
// `vehicle` used to be deliberately excluded from `stripItems` and reached
// only through an isolated, unlabeled icon button to the left of the strip
// (MapSpineView.bottomBar) - a real inconsistency the app's own
// accessibility hint had to explain away rather than fix. It is now a
// first-class member of the swipe strip like every other mode; that left
// icon button is repurposed as a "jump back to 现在/地图" shortcut (see
// MapSpineView.swift).
enum HomeMode: String, CaseIterable, Identifiable {
    case now
    case control
    case charge
    case vehicle
    case trips
    case mine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .now: return "现在"
        case .control: return "车控"
        case .charge: return "充电"
        case .vehicle: return "车辆"
        case .trips: return "出行"
        case .mine: return "我的"
        }
    }

    static func destination(for link: Deeplink) -> (mode: HomeMode, sub: HomeSub?) {
        switch link {
        case .vehicle: return (.vehicle, .profile)
        case .health: return (.vehicle, .health)
        case .service: return (.vehicle, .service)
        // Round 7 arbitration: matches the Deeplink.telemetry case added
        // in CarKeeperApp.swift - see that file's comment for why.
        case .telemetry: return (.vehicle, .telemetry)
        case .battery: return (.charge, nil)
        case .control: return (.control, nil)
        case .trips, .parking: return (.trips, .journeys)
        case .score: return (.trips, .score)
        case .dashboard: return (.trips, nil)
        case .mine: return (.mine, .settings)
        case .emergency: return (.mine, .emergency)
        case .dev: return (.mine, .dev)
        }
    }

    static let storageKey = "carkeeper_home_mode"

    // Round 6: `vehicle` no longer excluded - every mode, including 车辆,
    // is now reachable from the same swipe strip (see file header note).
    static var stripItems: [DSSwipeStrip.Item] {
        allCases.map { DSSwipeStrip.Item(id: $0.rawValue, title: $0.title) }
    }

    var accent: Color {
        let all = TokensPalette.pageAccents
        let i = Self.allCases.firstIndex(of: self) ?? 0
        return all.indices.contains(i) ? all[i] : TokensPalette.accent
    }


    static var wallpaperOrder: [HomeMode] { allCases.filter { $0 != .now } }

    static func wallpaperPosition(_ index: Double) -> Double {
        let screens = wallpaperOrder
        guard screens.count > 1 else { return 0 }
        let last = screens.count - 1
        let anchors: [Double] = screens.map { Double(allCases.firstIndex(of: $0) ?? 0) }
        if index <= anchors[0] { return 0 }
        for i in 0..<last where index <= anchors[i + 1] {
            let span = anchors[i + 1] - anchors[i]
            let t = span > 0 ? (index - anchors[i]) / span : 0
            return (Double(i) + t) / Double(last)
        }
        return 1
    }

    var headCards: [StackCard] {
        self == .now ? [] : [StackCard(id: "head", title: title,
                                       content: AnyView(HomeModeHead(mode: self)))]
    }
}

enum HomeSub: String, CaseIterable, Identifiable {
    case profile
    case health
    case service
    case telemetry
    case journeys
    case events
    case score
    case settings
    case emergency
    case dev

    var id: String { rawValue }

    var title: String {
        switch self {
        case .profile: return "档案"
        case .health: return "健康"
        case .service: return "保养"
        case .telemetry: return "参数"
        case .journeys: return "行程"
        case .events: return "事件"
        case .score: return "评分"
        case .settings: return "设置"
        case .emergency: return "应急"
        case .dev: return "诊断"
        }
    }

    // Round 6: added `.telemetry`（参数）作为第四个子 Tab —— 需求 B 新增的
    // “全车参数”功能点必须从一开始就安排进这里，而不是事后再找地方塞
    // （见 REFACTOR_SUMMARY.md 第六轮）。
    static let vehicleTabs: [HomeSub] = [.profile, .health, .service, .telemetry]
    static let tripsTabs: [HomeSub] = [.journeys, .events, .score]
    static let mineTabs: [HomeSub] = [.settings, .emergency, .dev]
}
