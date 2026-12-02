
import Foundation
import CoreLocation

@MainActor
final class RouteService: ObservableObject {
    static let shared = RouteService()

    struct Route {
        let points: [CLLocationCoordinate2D]
        let distanceMeters: Double
    }

    private static let base = "https://router.project-osrm.org/route/v1/driving/"

    private var cache: [String: Route] = [:]
    private var cacheOrder: [String] = []
    private let cacheCap = 64
    private var inflight: [String: Task<Route?, Never>] = [:]
    private var generation: Int = 0
    @Published private(set) var revision: Int = 0

    private init() {}

    /// 登出时清空路线缓存与在途请求：缓存键含起终点坐标，属于账号数据。
    func reset() {
        generation += 1
        inflight.values.forEach { $0.cancel() }
        inflight.removeAll()
        cache.removeAll()
        cacheOrder.removeAll()
        revision += 1
    }

    func route(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) async -> Route? {
        let epoch = generation
        let key = Self.key(a, b)
        if let hit = cache[key] {
            touch(key)
            return hit
        }
        if let flying = inflight[key] { return await flying.value }
        let task = Task<Route?, Never> { await Self.fetch(a, b) }
        inflight[key] = task
        let out = await task.value
        // reset() 之后才回来的响应属于上一个账号：不写缓存、不碰 inflight。
        guard epoch == generation else { return nil }
        inflight[key] = nil
        if let out {
            cache[key] = out
            touch(key)
            revision += 1
        }
        return out
    }

    private func touch(_ key: String) {
        if let i = cacheOrder.firstIndex(of: key) { cacheOrder.remove(at: i) }
        cacheOrder.append(key)
        while cacheOrder.count > cacheCap {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    func cached(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Route? {
        cache[Self.key(a, b)]
    }


    private static func fetch(_ a: CLLocationCoordinate2D,
                              _ b: CLLocationCoordinate2D) async -> Route? {
        let wa = ChinaDatum.wgs84(fromGCJ02: a)
        let wb = ChinaDatum.wgs84(fromGCJ02: b)
        // 第三方路由只需要「从哪到哪」，不需要米级精度。6 位小数约 0.1 m，
        // 4 位约 11 m —— 画线看不出差别，外发精度降两个数量级。
        let path = String(format: "%.4f,%.4f;%.4f,%.4f",
                          wa.longitude, wa.latitude, wb.longitude, wb.latitude)
        guard let url = URL(string: base + path
                            + "?overview=simplified&geometries=geojson&steps=false") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("CarKeeper/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let routes = obj["routes"] as? [[String: Any]],
              let first = routes.first,
              let geometry = first["geometry"] as? [String: Any],
              let coords = geometry["coordinates"] as? [[Double]] else {
            return nil
        }
        var points: [CLLocationCoordinate2D] = []
        points.reserveCapacity(coords.count)
        for pair in coords {
            guard pair.count >= 2 else { continue }
            let wgs = CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
            points.append(ChinaDatum.gcj02(fromWGS84: wgs))
        }
        guard points.count > 1 else { return nil }
        return Route(points: points,
                     distanceMeters: (first["distance"] as? Double) ?? 0)
    }

    private static func key(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> String {
        String(format: "%.5f,%.5f>%.5f,%.5f", a.latitude, a.longitude, b.latitude, b.longitude)
    }
}
