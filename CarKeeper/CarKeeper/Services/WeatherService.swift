import Foundation
import CoreLocation
import Combine


enum WMOWeather {
    static func text(_ code: Int) -> String? {
        switch code {
        case 0: return "晴"
        case 1: return "大致晴朗"
        case 2: return "局部多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻毛毛雨"
        case 61, 63, 65: return "雨"
        case 66, 67: return "冻雨"
        case 71, 73, 75: return "雪"
        case 77: return "雪粒"
        case 80, 81, 82: return "阵雨"
        case 85, 86: return "阵雪"
        case 95: return "雷暴"
        case 96, 99: return "雷暴伴冰雹"
        default: return nil
        }
    }
}

struct SkyWeather: Equatable {
    var cloudCover: Double
    var precipitation: Double
    var temperatureC: Double
    var code: Int
    var fetchedAt: Date
    var latitude: Double
    var longitude: Double

    func ageMinutes(at now: Date) -> Double { now.timeIntervalSince(fetchedAt) / 60 }

    var cloudText: String { "\(Int(cloudCover.rounded()))%" }

    var precipitationText: String { String(format: "%.1f mm/h", precipitation) }

    var temperatureText: String { String(format: "%.1f ℃", temperatureC) }

    var codeText: String { WMOWeather.text(code) ?? "天气码 \(code)" }

    func sourceText(at now: Date) -> String {
        "Open-Meteo 实况 · \(Int(ageMinutes(at: now).rounded())) 分钟前"
    }
}

@MainActor
final class WeatherService: ObservableObject {

    static let shared = WeatherService()

    enum Status: Equatable {
        case idle
        case loading
        case ok
        case failed(String)
    }

    @Published private(set) var current: SkyWeather?
    @Published private(set) var status: Status = .idle


    nonisolated static let refreshMinutes: Double = 15
    nonisolated static let moveThresholdMeters: Double = 5_000
    nonisolated static let host = "api.open-meteo.com"

    private var inFlightTask: Task<Void, Never>?
    private var lastSuccess: Date?
    private var lastFailure: Date?
    private var generation: Int = 0

    private init() {}

    /// 登出时丢弃天气快照与在途请求：快照里带经纬度。
    func reset() {
        generation += 1
        inFlightTask?.cancel()
        inFlightTask = nil
        current = nil
        status = .idle
        lastSuccess = nil
        lastFailure = nil
    }


    nonisolated static func requestURL(latitude: Double, longitude: Double) -> URL? {
        let lat = (latitude * 100).rounded() / 100
        let lon = (longitude * 100).rounded() / 100
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/v1/forecast"
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", lon)),
            URLQueryItem(name: "current", value: "cloud_cover,precipitation,temperature_2m,weather_code"),
            URLQueryItem(name: "timezone", value: "UTC")
        ]
        return comps.url
    }

    nonisolated static func parse(_ data: Data,
                                  latitude: Double,
                                  longitude: Double,
                                  at now: Date) -> SkyWeather? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cur = obj["current"] as? [String: Any] else { return nil }
        guard let cloud = (cur["cloud_cover"] as? NSNumber)?.doubleValue,
              let temp = (cur["temperature_2m"] as? NSNumber)?.doubleValue else { return nil }
        let precip = (cur["precipitation"] as? NSNumber)?.doubleValue ?? 0
        let code = (cur["weather_code"] as? NSNumber)?.intValue ?? -1
        return SkyWeather(cloudCover: min(max(cloud, 0), 100),
                          precipitation: max(0, precip),
                          temperatureC: temp,
                          code: code,
                          fetchedAt: now,
                          latitude: latitude,
                          longitude: longitude)
    }


    func refreshIfNeeded(coordinate: CLLocationCoordinate2D, force: Bool = false) async {
        if let task = inFlightTask {
            await task.value
            return
        }
        let now = Date()
        if !force {
            if let lastFailure, now.timeIntervalSince(lastFailure) < 60 { return }
            if let snapshot = current, let last = lastSuccess,
               now.timeIntervalSince(last) < Self.refreshMinutes * 60,
               Self.distanceMeters(from: snapshot, to: coordinate) < Self.moveThresholdMeters {
                return
            }
        }
        await runFetch(coordinate: coordinate, at: now)
    }

    func refresh(coordinate: CLLocationCoordinate2D) async {
        if let task = inFlightTask {
            await task.value
            return
        }
        await runFetch(coordinate: coordinate, at: Date())
    }

    private func runFetch(coordinate: CLLocationCoordinate2D, at now: Date) async {
        let epoch = generation
        let task = Task { await self.fetch(coordinate: coordinate, at: now, epoch: epoch) }
        inFlightTask = task
        await task.value
        if epoch == generation { inFlightTask = nil }
    }

    private func fetch(coordinate: CLLocationCoordinate2D, at now: Date, epoch: Int) async {
        guard epoch == generation else { return }
        status = .loading
        // Round 5 arbitration：`coordinate` 来自 `store.location.currentLocation`，
        // 即 `getCarLocation?mapType=GCJ02` 返回的火星坐标系；Open-Meteo 和
        // RouteService 调用的 OSRM 一样是基于真实 WGS-84 坐标系的第三方服务。
        // RouteService.fetch 在发请求前专门做了 `ChinaDatum.wgs84(fromGCJ02:)`
        // 转换，这里原来完全没做，直接把 GCJ-02 坐标当 WGS-84 发出去，会在境内
        // 查到偏移几十到几百米甚至公里级的错误天气点。只转换"发给第三方接口"
        // 这一步，`current`/`distanceMeters` 等内部状态仍然用原始 GCJ-02 坐标，
        // 不影响既有的"车有没有挪动超过阈值"判断逻辑。
        let wgs = ChinaDatum.wgs84(fromGCJ02: coordinate)
        guard let url = Self.requestURL(latitude: wgs.latitude, longitude: wgs.longitude) else {
            guard epoch == generation else { return }
            status = .failed("坐标无效")
            return
        }
        do {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 20
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard epoch == generation else { return }
            guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
            guard let parsed = Self.parse(data,
                                          latitude: coordinate.latitude,
                                          longitude: coordinate.longitude,
                                          at: Date()) else {
                status = .failed("取不到天气")
                lastFailure = Date()
                return
            }
            current = parsed
            status = .ok
            lastSuccess = Date()
            lastFailure = nil
        } catch {
            guard epoch == generation, !Task.isCancelled else { return }
            status = .failed(error.localizedDescription)
            lastFailure = Date()
        }
    }


    nonisolated static func distanceMeters(from snapshot: SkyWeather,
                                           to coordinate: CLLocationCoordinate2D) -> Double {
        let a = CLLocation(latitude: snapshot.latitude, longitude: snapshot.longitude)
        let b = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return a.distance(from: b)
    }
}
