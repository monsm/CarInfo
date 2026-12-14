import Foundation
import Security


enum APIConfig {
    static let authURL = "https://scrm.changan.com.cn/app-m/prod-api/auth/cac"
    static let baseURL = "https://m.iov.changan.com.cn"
    static let userAgent = "changAnFan/4.6.3 (iPhone; iOS 26.5; Scale/3.00)"
    static let registrationId = "2c8735c5a6f753229aec45789dcd3a1f4"
    static let version = "4.6.3"
}


let tokenStorageKey = "car_token_config"
let cacheStorageKey = "car_data_cache"

enum TokenStore {
    private static let service = "com.you.CarKeeper.token"
    private static let account = "car_token_config"

    private static let lock = NSLock()
    private static var cached: TokenConfig?
    private static var didLoad = false
    private static var generation: UInt64 = 0

    static func sessionGeneration() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    static func isExpiringSoon(margin: TimeInterval = 300) -> Bool {
        guard let cfg = read(), let exp = cfg.expiresAt else { return false }
        return exp.timeIntervalSinceNow <= margin
    }

    private static func baseQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func readKeychain() -> Data? {
        var q = baseQuery()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    private static func writeKeychain(_ data: Data) {
        let query = baseQuery()
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updated = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if updated == errSecItemNotFound {
            var add = query
            add.merge(attrs) { _, new in new }
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func clear() {
        SecItemDelete(baseQuery() as CFDictionary)
        UserDefaults.standard.removeObject(forKey: tokenStorageKey)
        lock.lock()
        cached = nil
        didLoad = true
        generation &+= 1
        lock.unlock()
    }

    static func read() -> TokenConfig? {
        lock.lock()
        if didLoad {
            let hit = cached
            lock.unlock()
            return hit
        }
        lock.unlock()

        var loaded: TokenConfig?
        if let legacy = UserDefaults.standard.data(forKey: tokenStorageKey) {
            writeKeychain(legacy)
            UserDefaults.standard.removeObject(forKey: tokenStorageKey)
            loaded = try? JSONDecoder().decode(TokenConfig.self, from: legacy)
        } else if let data = readKeychain() {
            loaded = try? JSONDecoder().decode(TokenConfig.self, from: data)
        }
        lock.lock()
        cached = loaded
        didLoad = true
        lock.unlock()
        return loaded
    }

    static func write(_ cfg: TokenConfig) {
        guard let data = try? JSONEncoder().encode(cfg) else { return }
        writeKeychain(data)
        lock.lock()
        cached = cfg
        didLoad = true
        lock.unlock()
    }

    static func currentToken() -> String {
        read()?.accessToken ?? ""
    }

    static func save(_ cfg: TokenConfig) {
        TokenStore.write(cfg)
        let logged = !cfg.accessToken.isEmpty
        let mob = cfg.mobile
        Task { @MainActor in
            AppStore.shared.isLoggedIn = logged
            AppStore.shared.phone = mob
        }
    }
}


struct APIError: LocalizedError {
    let message: String
    var expired: Bool = false
    var noRefresh: Bool = false
    var statusCode: Int? = nil

    var errorDescription: String? { message }

    var isAuthFailure: Bool {
        if expired || noRefresh { return true }
        // 403 是「这个账号没有这个能力」或服务端功能闸门，不代表会话死了。
        // 旧逻辑把 403 也当登录失效，会把用户直接踢回登录页（2026-12 审计 NET-4）。
        return statusCode == 401
    }

    var forbidden: Bool { statusCode == 403 }
}


final class APIClient: @unchecked Sendable {
    static let shared = APIClient()

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.httpAdditionalHeaders = ["User-Agent": APIConfig.userAgent, "Accept": "*/*"]
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 60
        cfg.httpCookieStorage = nil
        self.session = URLSession(configuration: cfg)
    }

    struct Response {
        let status: Int
        let body: Data
        var text: String { String(data: body, encoding: .utf8) ?? "" }
    }

    struct Envelope {
        var ok: Bool
        var code: Int?
        var message: String
        var data: Any?
        var expired: Bool
    }

    static func decodeEnvelope(_ text: String) -> Envelope {
        guard let dict = jsonToAny(text) else {
            return Envelope(ok: false, code: nil, message: "响应解析失败", data: nil, expired: false)
        }
        let success = ciBool(dict, ["Success"])
        let code = ciNumber(dict, ["Code", "code"]).map { Int($0) }
        let message = ciString(dict, ["Msg", "msg", "Message", "message"]) ?? ""
        var data = ciPick(dict, ["Data", "data"])
        if let s = data as? String, let parsed = jsonValue(s) { data = parsed }

        var ok: Bool
        if let success {
            ok = success
        } else if let code {
            ok = (code == 0 || code == 200)
        } else {
            // 既没有 Success 也没有 Code 的响应不能被当成成功：以前这里
            // 返回 true，一个 HTML 错误页或半截 JSON 也能通过（2026-12
            // 审计 NET-2）。所有已知接口都带 code/Success，收紧是安全的。
            ok = false
        }

        let lowered = message.lowercased()
        let expired = code == 401
            || (code == 2 && (lowered.contains("token")
                              || lowered.contains("expired")
                              || lowered.contains("登录")
                              || lowered.contains("失效")))
        return Envelope(ok: ok, code: code, message: message, data: data, expired: expired)
    }

    private static func classifyResponse(status: Int, text: String, envelope: Envelope) -> APIError? {
        if status == 401 || envelope.expired {
            var err = APIError(message: envelope.message.isEmpty ? "token expired" : envelope.message)
            err.expired = true
            err.statusCode = status
            return err
        }
        if text.range(of: "token expired", options: .caseInsensitive) != nil {
            var err = APIError(message: "token expired")
            err.expired = true
            err.statusCode = status
            return err
        }
        if status == 403 {
            // 403 是能力/权限问题，不是会话过期：不要走 invalidateSession()。
            var err = APIError(message: envelope.message.isEmpty
                              ? "当前账号没有这个权限" : envelope.message)
            err.statusCode = status
            return err
        }
        if !(200..<300).contains(status) {
            let redacted = RawLogStore.shared.redact(String(text.prefix(400)))
            var err = APIError(message: "HTTP \(status): \(redacted.prefix(200))")
            err.statusCode = status
            return err
        }
        return nil
    }

    func request(url: String, method: String = "POST", body: Any? = nil, token: String? = nil,
                 retryable: Bool = true) async throws -> Response {
        guard let u = URL(string: url) else {
            throw APIError(message: "非法 URL：\(url)")
        }
        var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData)
        req.httpMethod = method
        req.setValue(APIConfig.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let body {
            let data: Data
            switch body {
            case let s as String: data = s.data(using: .utf8) ?? Data()
            default: data = try JSONSerialization.data(withJSONObject: body, options: [])
            }
            req.httpBody = data
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        RawLogStore.shared.logRequest(method: method, url: url, body: req.httpBody)

        let oneShot: () async throws -> Response = { [self] in
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw APIError(message: "无效的 HTTP 响应")
            }
            let ct = (http.value(forHTTPHeaderField: "Content-Type")) ?? ""
            RawLogStore.shared.logResponse(status: http.statusCode, url: url, body: data, contentType: ct)

            let text = String(data: data, encoding: .utf8) ?? ""
            if let failure = Self.classifyResponse(status: http.statusCode,
                                                   text: text,
                                                   envelope: Self.decodeEnvelope(text)) {
                throw failure
            }
            return Response(status: http.statusCode, body: data)
        }

        if retryable {
            let op = "\(method) \(Self.redactedURL(url))"
            return try await Retrier.global.run(oneShot, label: op)
        }
        return try await oneShot()
    }

    static func redactedURL(_ url: String) -> String {
        var out = url
        let token = TokenStore.currentToken()
        if token.count >= 8 { out = out.replacingOccurrences(of: token, with: "***") }
        if let q = out.firstIndex(of: "?") { out = String(out[..<q]) }
        return out
    }

    func unpack(_ text: String) -> (ok: Bool, data: Any?, msg: String) {
        let env = Self.decodeEnvelope(text)
        return (env.ok, env.data, env.message)
    }


    func signF(uuid: String, tt: String) -> String {
        MD5.hash("WDNH" + MD5.hash(APIConfig.version) + "SEOB" + MD5.hash("1")
            + "WEBV" + MD5.hash("1.0") + "ZXOYX" + MD5.hash(uuid)
            + "OHJHQ" + MD5.hash(tt) + "BGJM")
    }

    func deviceId() -> String {
        "9999999723755" + String(30 + Int.random(in: 0...6))
    }

    private func buildParams(phone: String, extra: [String: String] = [:]) -> [String: String] {
        let uuid = Self.makeUUID()
        let tt = String(Date().timeIntervalSince1970 * 1000)
        var p: [String: String] = [
            "picKey": "null", "code": "null", "a": "1.0", "b": "1", "c": APIConfig.version,
            "d": tt, "e": uuid, "f": signF(uuid: uuid, tt: tt), "id": deviceId(),
            "smsCode": "null", "pageSize": "null", "type": "1", "pageNum": "null",
            "picCode": "null", "labelList": "null", "biz": "0", "password": "null",
            "csrfToken": "null", "registrationId": APIConfig.registrationId, "tel": "null",
            "modulus": "null", "username": phone
        ]
        for (k, v) in extra { p[k] = v }
        return p
    }

    private static func makeUUID() -> String {
        let tpl = "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"
        var out = ""
        for c in tpl {
            switch c {
            case "x": out += String(Int.random(in: 0...15), radix: 16)
            case "y": out += String((Int.random(in: 0...3) | 8), radix: 16)
            default: out.append(c)
            }
        }
        return out
    }

    func smsSend(phone: String, picCode: String) async -> (ok: Bool, noRecord: Bool, msg: String) {
        let params = buildParams(phone: phone, extra: [
            "smsCode": "null", "picCode": picCode, "code": picCode, "biz": "null",
            "tel": phone, "picKey": phone
        ])
        let sendOnce: () async throws -> Response = { [self] in
            try await request(url: "\(APIConfig.authURL)\(CAEndpoint.authSmsSend)",
                              method: "POST", body: params, retryable: false)
        }
        do {
            var res = try await sendOnce()
            if isNoRecordResp(res.text) {
                try await Task.sleep(nanoseconds: 600_000_000)
                res = try await sendOnce()
            }
            let (ok, _, msg) = unpack(res.text)
            if ok { return (true, false, "短信发送成功") }
            let raw = String(res.text.prefix(160))
            let noRecord = isNoRecordResp(res.text)
            let codeMismatch = !noRecord
                && res.text.range(of: #"\"code\"\s*:\s*500"#, options: .regularExpression) != nil
            let m: String
            if codeMismatch {
                m = "验证码不正确或已失效，请刷新后重新发送"
            } else if !msg.isEmpty {
                m = msg
            } else {
                m = "发送失败"
            }
            return (false, noRecord, "\(m)（服务端响应: \(raw)）")
        } catch {
            return (false, false, "发送失败：\(error.localizedDescription)")
        }
    }

    func getPicCode(phone: String) async -> Data? {
        do {
            let key = phone.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? phone
            let res = try await request(
                url: "\(APIConfig.authURL)\(CAEndpoint.authPicSend)?picKey=\(key)",
                method: "GET"
            )
            return res.body
        } catch {
            RawLogStore.shared.logError(method: "GET", url: "picSend", message: error.localizedDescription)
            return nil
        }
    }

    func login(phone: String, smsCode: String, picCode: String) async throws -> String {
        let params = buildParams(
            phone: phone,
            extra: ["smsCode": smsCode, "picCode": picCode,
                    "picKey": "null", "code": "null"]
        )
        let res = try await request(url: "\(APIConfig.authURL)\(CAEndpoint.authAppLogin)",
                                    method: "POST", body: params, retryable: false)
        let (ok, data, msg) = unpack(res.text)
        guard ok, let d = data else {
            let reason = msg.isEmpty ? "未收到有效登录凭证" : msg
            throw APIError(message: "登录失败：\(reason)")
        }
        let dict = d as? [String: Any] ?? [:]
        let token = ciString(dict, ["access_token", "accessToken", "access_Token"])
        guard let t = token, !t.isEmpty else {
            throw APIError(message: "登录失败：凭证无效")
        }
        let refresh = ciString(dict, ["refresh_token", "refreshToken"]) ?? ""
        TokenStore.save(TokenConfig(accessToken: t,
                                    refreshToken: refresh,
                                    mobile: phone,
                                    updateTime: Date().description))
        // Round 29: a fresh successful login re-establishes the session,
        // so the one-shot invalidation guard below must be armed again -
        // otherwise a *second* dead session later in the app's lifetime
        // would silently no-op invalidateSession() forever after the first.
        Self.resetInvalidationGuard()
        return t
    }

    func isNoRecordResp(_ text: String) -> Bool {
        let env = Self.decodeEnvelope(text)
        let lowered = env.message.lowercased()
        return env.code == 500 && (lowered.isEmpty || lowered == "null")
    }

    private func authenticated(_ path: String, query: [String: String] = [:],
                               method: String = "POST", retryable: Bool = true) async throws -> Response {
        if TokenStore.isExpiringSoon() {
            try? await refreshOnce()
        }
        var comps = URLComponents(string: APIConfig.baseURL + path)
        var items = [URLQueryItem(name: "token", value: TokenStore.currentToken())]
        for (k, v) in query.sorted(by: { $0.key < $1.key }) {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps?.queryItems = items
        guard let url = comps?.url?.absoluteString else {
            throw APIError(message: "非法 URL：\(path)")
        }
        return try await request(url: url, method: method, body: [:],
                                 token: TokenStore.currentToken(), retryable: retryable)
    }

    private func getEntity(_ path: String, query: [String: String] = [:]) async throws -> [String: Any]? {
        try await withRefresh { [self] in
            let res = try await authenticated(path, query: query)
            let env = Self.decodeEnvelope(res.text)
            guard env.ok else { throw APIError(message: env.message.isEmpty ? "请求失败" : env.message) }
            return unwrapEntity(env.data)
        }
    }


    func getCars() async throws -> [[String: Any]] {
        try await withRefresh { [self] in
            let res = try await authenticated(CAEndpoint.myCars, query: ["isNev": "1"])
            let env = Self.decodeEnvelope(res.text)
            guard env.ok else { throw APIError(message: env.message.isEmpty ? "获取车辆列表失败" : env.message) }
            if let arr = env.data as? [[String: Any]] { return arr }
            if let arr = env.data as? [Any] { return arr.compactMap { $0 as? [String: Any] } }
            let keys = (jsonToAny(res.text)?.keys.sorted() ?? []).joined(separator: ",")
            throw APIError(message: "车辆列表格式异常（顶层键：\(keys)）")
        }
    }

    func getUser() async throws -> [String: Any]? {
        try await withRefresh { [self] in
            let res = try await authenticated(CAEndpoint.userInfo)
            let env = Self.decodeEnvelope(res.text)
            guard env.ok else { throw APIError(message: env.message.isEmpty ? "获取用户信息失败" : env.message) }
            if let arr = env.data as? [Any], let first = arr.first as? [String: Any] { return first }
            if let obj = env.data as? [String: Any] { return obj }
            throw APIError(message: "用户信息格式异常")
        }
    }

    func getCarCheck(carId: String) async throws -> [String: Any]? {
        try await getEntity(CAEndpoint.carCheck,
                            query: ["carId": carId, "isNev": "1"])
    }

    func getCarPm25(carId: String) async throws -> [String: Any]? {
        try await getEntity(CAEndpoint.carPm25, query: ["carId": carId])
    }

    func getCharge(carId: String) async throws -> [String: Any]? {
        try await getEntity(CAEndpoint.chargeInfo, query: ["carId": carId])
    }

    func getControl(carId: String) async throws -> [String: Any]? {
        try await getEntity(CAEndpoint.controlStatus, query: ["carId": carId])
    }

    func getControlInfo(carId: String, taskId: String) async
        -> (ok: Bool, data: [String: Any]?, msg: String, forbidden: Bool) {
        do {
            let res = try await withRefresh { [self] in
                // Round 12：这里是指令结果确认轮询的单次 tick，外层 CommandCenter.startPolling()
                // 本身已经是"5秒一次、最多12次"的重试循环，内层不应再叠加 Retrier 的指数重试，
                // 否则单次 tick 最坏情况下会卡住远超 5 秒，拖垮"60 秒无终态"的承诺。
                try await authenticated(CAEndpoint.controlInfo, query: ["carId": carId, "id": taskId], retryable: false)
            }
            let env = Self.decodeEnvelope(res.text)
            return (env.ok, env.data as? [String: Any], env.message, false)
        } catch {
            return (false, nil, error.localizedDescription,
                    (error as? APIError)?.forbidden ?? false)
        }
    }

    func getLocation(carId: String) async throws -> [String: Any]? {
        try await getEntity(CAEndpoint.carLocation,
                            query: ["carId": carId, "mapType": "GCJ02"])
    }

    static let messageDays = 30

    static let messageSliceDays = 7

    static let messageCap = 2000

    func getMessages() async throws -> [[String: Any]] {
        let cars = await MainActor.run { AppStore.shared.vehicle.cars }
        return try await withRefresh {
            let api = APIClient.shared
            let windows = Self.messageWindows(days: Self.messageDays,
                                              sliceDays: Self.messageSliceDays)

            var texts: [String] = []
            var firstError: APIError?
            await withTaskGroup(of: Result<[String], APIError>.self) { group in
                for w in windows {
                    group.addTask {
                        do { return .success(try await api.messagesPages(from: w.start, to: w.end)) }
                        catch let e as APIError { return .failure(e) }
                        catch { return .failure(APIError(message: error.localizedDescription)) }
                    }
                }
                for await r in group {
                    switch r {
                    case .success(let t): texts.append(contentsOf: t)
                    case .failure(let e):
                        if firstError == nil || (e.expired && !(firstError?.expired ?? false)) {
                            firstError = e
                        }
                    }
                }
            }
            if let e = firstError, e.expired { throw e }
            if texts.isEmpty, let e = firstError { throw e }
            let batches = texts.map { Self.parseMessages($0, cars: cars) }
            return Self.mergeMessages(batches)
        }
    }

    static func messageWindows(days: Int, sliceDays: Int = 7,
                               now: Date = Date()) -> [(start: Date, end: Date)] {
        let spanSeconds = Double(max(1, days)) * 24 * 3600
        let sliceSeconds = Double(max(1, sliceDays)) * 24 * 3600
        let floorDate = now.addingTimeInterval(-spanSeconds)
        var out: [(start: Date, end: Date)] = []
        var end = now
        while end > floorDate {
            let start = max(end.addingTimeInterval(-sliceSeconds), floorDate)
            out.append((start, end))
            end = start
        }
        return out
    }

    private func messagesPages(from start: Date, to end: Date) async throws -> [String] {
        var texts: [String] = []
        var page = 1
        while page <= 10 {
            let res = try await request(url: messagesURL(from: start, to: end, page: page),
                                        method: "POST", body: [:], token: TokenStore.currentToken())
            texts.append(res.text)
            guard Self.messageHasMore(res.text) else { break }
            page += 1
        }
        return texts
    }

    static func messageHasMore(_ text: String) -> Bool {
        guard let dict = jsonToAny(text),
              let shell = ciObject(dict, ["data", "Data"]) else { return false }
        // Round 5 arbitration：原来把 `size`（请求回显的页容量上限，真实日志里
        // 是固定 2000）误当成"本页应有条数"的承诺值，要求
        // `numberOfElements >= size` 才算"还有更多页"。真实抓包里
        // `{"last":false,"numberOfElements":56,"size":2000,"totalPages":3}`
        // 这种完全正常的情况下 `56 >= 2000` 永远是 false，导致分页在第 1 页就
        // 被误判为"没有更多页"而提前终止，后面的消息被静默丢弃。分页判断只应
        // 以服务端显式给出的 `last` 字段为准。
        let last = ciBool(shell, ["last"]) ?? true
        return !last
    }

    private func messagesURL(from start: Date, to end: Date, page: Int = 1) -> String {
        // 服务端按东八区解析 startTime/endTime。用本机时区格式化，海外用户
        // 的窗口会整体平移，边缘消息会漏或重（2026-12 审计 DATA-12）。
        let f: (Date) -> String = { d in
            DateText.shared.string(d, "yyyy-MM-dd HH:mm:ss",
                                   locale: "en_US_POSIX",
                                   timeZone: DateText.serverTimeZone)
        }
        let enc: (String) -> String = { s in s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s }
        let pageParam = page <= 1 ? "" : String(page)
        var url = "\(APIConfig.baseURL)\(CAEndpoint.messages)?actionType=2"
        url += "&page=\(pageParam)&limit=2000"
        url += "&startTime=\(enc(f(start)))&endTime=\(enc(f(end)))"
        url += "&token=\(TokenStore.currentToken())"
        return url
    }


    struct MessageProbe: Identifiable {
        var id: String { title }
        let title: String
        let url: String
        let status: Int?
        let bytes: Int
        let keys: [String]
        let declared: Int?
        let pages: Int?
        let parsed: Int
        let newest: String?
        let oldest: String?
        let note: String
    }

    func probeMessageWindow(_ title: String, from start: Date, to end: Date) async -> MessageProbe {
        let raw = messagesURL(from: start, to: end)
        let safe = Self.maskedToken(raw)
        do {
            let res = try await request(url: raw, method: "POST", body: [:],
                                        token: TokenStore.currentToken())
            return Self.describeProbe(title: title, url: safe, status: res.status, body: res.text)
        } catch let e as APIError {
            return MessageProbe(title: title, url: safe, status: e.statusCode, bytes: 0, keys: [],
                                declared: nil, pages: nil, parsed: 0, newest: nil, oldest: nil,
                                note: e.message)
        } catch {
            return MessageProbe(title: title, url: safe, status: nil, bytes: 0, keys: [],
                                declared: nil, pages: nil, parsed: 0, newest: nil, oldest: nil,
                                note: error.localizedDescription)
        }
    }

    private static func describeProbe(title: String, url: String,
                                      status: Int, body: String) -> MessageProbe {
        let dict = jsonToAny(body)
        let shell = ciObject(dict, ["Data", "data"])
        let rows = dict.map { messageArray($0) } ?? []
        let times = rows.compactMap { ciString($0, ["CreatedAt", "createdAt"]) }.sorted()
        var note = ""
        if dict == nil, !body.isEmpty {
            note = "不是 JSON：" + String(body.prefix(120))
        }
        return MessageProbe(title: title, url: url, status: status,
                            bytes: body.utf8.count,
                            keys: dict?.keys.sorted() ?? [],
                            declared: ciNumberInt(shell, ["numberOfElements"]),
                            pages: ciNumberInt(shell, ["totalPages"]),
                            parsed: Self.parseMessages(body).count,
                            newest: times.last, oldest: times.first,
                            note: note)
    }

    static func maskedToken(_ url: String) -> String {
        let t = TokenStore.currentToken()
        guard t.count >= 8 else { return url }
        return url.replacingOccurrences(of: t, with: "***")
    }

    static func mergeMessages(_ batches: [[[String: Any]]]) -> [[String: Any]] {
        var seen = Set<String>()
        var out: [[String: Any]] = []
        for batch in batches {
            for m in batch {
                let id = ciString(m, ["StubId", "stubId"]) ?? ciString(m, ["Id", "id"]) ?? ""
                if !id.isEmpty, !seen.insert(id).inserted { continue }
                out.append(m)
            }
        }
        out.sort { (ciString($0, ["CreatedAt", "createdAt"]) ?? "") >
                   (ciString($1, ["CreatedAt", "createdAt"]) ?? "") }
        guard out.count > messageCap else { return out }
        // 点火/熄火行是行程的分界（2026-12 审计 DATA-REV-2）：直接 prefix 截断会
        // 把窗口边缘的行程静默吃掉。先无条件保留事件行，普通消息按剩余额度保留。
        func isTripEvent(_ m: [String: Any]) -> Bool {
            let kind = (ciString(m, ["InfoTypeId", "infoTypeId"]) ?? "").uppercased()
            return kind == "IGNITION" || kind == "FLAMEOUT"
        }
        let events = out.filter(isTripEvent)
        let eventCount = events.count
        if eventCount >= messageCap {
            Log.notice("mergeMessages: 事件行 \(eventCount) 条超过上限 \(messageCap)，只保留最新 \(messageCap) 条", .messages)
            return Array(events.prefix(messageCap))
        }
        var budget = messageCap - eventCount
        var kept: [[String: Any]] = []
        kept.reserveCapacity(messageCap)
        for m in out {
            if isTripEvent(m) { kept.append(m); continue }
            if budget > 0 { kept.append(m); budget -= 1 }
        }
        return kept
    }

    static func parseMessages(_ text: String, cars: [[String: Any]] = []) -> [[String: Any]] {
        let dict = jsonToAny(text) ?? [:]
        let content = Self.messageArray(dict)
        if content.isEmpty {
            let top = dict.keys.sorted().joined(separator: ",")
            Log.notice("parseMessages: 0 条；JSON 顶层键=[\(top)] 响应长度=\(text.count)", .messages)
        }
        var plateOf: [String: String] = [:]
        for c in cars {
            let id = ciString(c, ["carId", "CarId"]) ?? ""
            let plate = ciString(c, ["plateNumber", "PlateNumber"]) ?? ""
            if !id.isEmpty, !plate.isEmpty { plateOf[id] = plate }
        }
        return content.map { m in
            var copy = m
            if let id = ciString(m, ["realReceiverId"]), let plate = plateOf[id] {
                copy["receiverPlate"] = plate
            }
            return copy
        }
    }

    private static func messageArray(_ dict: [String: Any]) -> [[String: Any]] {
        for shellKey in ["Data", "data", "Result", "result"] {
            guard let shell = ciPick(dict, [shellKey]) else { continue }
            if let arr = shell as? [[String: Any]], !arr.isEmpty { return arr }
            if let any = shell as? [Any] {
                let arr = any.compactMap { $0 as? [String: Any] }
                if !arr.isEmpty { return arr }
            }
            if let obj = shell as? [String: Any] {
                for listKey in ["Content", "content", "records", "list", "rows", "items"] {
                    if let inner = ciArray(obj, [listKey]) { return inner }
                }
            }
        }
        for listKey in ["Content", "content", "records", "list", "rows", "items"] {
            if let arr = ciArray(dict, [listKey]) { return arr }
        }
        return []
    }

    func sendControlCommand(cmd: String, carId: String, pin: String,
                            temperature: Int = 17) async throws -> [String: Any]? {
        try await withRefresh { [self] in
            var query = ["pin": pin, "cmd": cmd, "carId": carId, "phoneType": "", "phoneId": ""]
            if cmd == "OpenAir" { query["temperature"] = String(temperature) }
            let res = try await authenticated(CAEndpoint.control, query: query, retryable: false)
            let env = Self.decodeEnvelope(res.text)
            guard env.ok else { throw APIError(message: env.message.isEmpty ? "执行失败" : env.message) }
            return env.data as? [String: Any]
        }
    }

    private let refreshInFlight = AtomicTaskHolder()

    // Round 29: guards invalidateSession() against concurrent/duplicate
    // invalidation. Several calls can race here in practice -
    // `AppStore.gather()` / `getMessages()` fire 4-6 endpoints in parallel
    // via `withTaskGroup`, and if the token is already dead every one of
    // them independently hits the `.expired` catch branch in `withRefresh`
    // and calls `invalidateSession()` from its own task. Without a guard,
    // a single real session loss could trigger `AppStore.shared.logout()`
    // (and its "登录已过期" toast) N times back-to-back. `logout()` itself
    // is written to be idempotent - clearing already-empty arrays, removing
    // already-removed UserDefaults keys, stopping already-stopped timers -
    // so repeat calls would not corrupt state, but they would re-trigger
    // visible side effects (the toast's VoiceOver announcement/animation)
    // and do pointless repeat work. This flag makes the real cleanup run
    // exactly once per dead session; `login()` resets it once a new
    // session is established.
    private static let invalidationLock = NSLock()
    private static var isInvalidated = false

    private static func resetInvalidationGuard() {
        invalidationLock.lock()
        isInvalidated = false
        invalidationLock.unlock()
    }

    private func refreshOnce() async throws {
        guard let cfg = TokenStore.read(), !cfg.refreshToken.isEmpty else {
            var e = APIError(message: "未找到刷新凭证，请重新登录")
            e.noRefresh = true
            throw e
        }
        let generation = TokenStore.sessionGeneration()
        try await refreshInFlight.runOnce { [self] in
            let res = try await request(url: "\(APIConfig.authURL)\(CAEndpoint.authRefresh)", method: "POST",
                                        body: ["refreshToken": cfg.refreshToken], retryable: false)
            let env = Self.decodeEnvelope(res.text)
            guard env.ok, let d = env.data as? [String: Any] else {
                var e = APIError(message: "Token 刷新失败：\(env.message.isEmpty ? "未知错误" : env.message)")
                e.noRefresh = true
                throw e
            }
            let statusCode = ciNumber(d, ["status_code", "statusCode"]).map { Int($0) }
            if let statusCode, statusCode != 0 {
                var e = APIError(message: "Token 刷新失败：\(ciString(d, ["message", "msg"]) ?? "status \(statusCode)")")
                e.noRefresh = true
                throw e
            }
            guard let t = ciString(d, ["access_token", "accessToken", "access_Token"]), !t.isEmpty else {
                var e = APIError(message: "Token 刷新失败：响应中未找到 access_token")
                e.noRefresh = true
                throw e
            }
            guard TokenStore.sessionGeneration() == generation else {
                var e = APIError(message: "登录状态已变更")
                e.noRefresh = true
                throw e
            }
            let newRefresh = ciString(d, ["refresh_token", "refreshToken"]) ?? cfg.refreshToken
            let expiresIn = ciNumber(d, ["expires_in", "expiresIn"]).map { TimeInterval($0) }
            TokenStore.save(TokenConfig(accessToken: t,
                                        refreshToken: newRefresh,
                                        mobile: cfg.mobile,
                                        updateTime: Date().description,
                                        expiresAt: expiresIn.map { Date().addingTimeInterval($0) }))
        }
    }

    private func withRefresh<T>(_ fn: @escaping () async throws -> T) async throws -> T {
        do {
            return try await fn()
        } catch let err as APIError where err.expired {
            do {
                try await refreshOnce()
            } catch {
                if let e = error as? APIError, e.noRefresh || e.expired {
                    invalidateSession()
                }
                throw error
            }
            do {
                return try await fn()
            } catch let retryErr as APIError where retryErr.expired {
                invalidateSession()
                throw retryErr
            }
        }
    }

    // Round 29 fix: round 28's coupling audit confirmed this used to only
    // flip `AppStore.shared.isLoggedIn = false` - a 401/refresh-failure
    // invalidation left RefreshLoop/KeepAwake running and every sub-store's
    // cache/history/PIN intact while the UI already looked logged-out. This
    // now calls the real `AppStore.shared.logout()` - the same coordinator
    // method `MineView`'s user-initiated "退出登录" button calls - so both
    // the passive (session expired) and active (user tapped logout) paths
    // share one cleanup implementation instead of two independently
    // maintained ones. `logout()` is a plain synchronous `@MainActor`
    // method with no alert/confirmation UI of its own (any confirmation
    // dialog lives in the caller, e.g. MineView's button) - it is pure
    // state teardown, so reusing it here does not pull in any behavior
    // that only makes sense for a user-initiated logout. It already posts
    // `.didLogout` itself, so this no longer posts a second time.
    //
    // Reentrancy: `invalidationLock`/`isInvalidated` declared above ensure
    // this body runs at most once per dead session even when several
    // in-flight requests (e.g. the parallel endpoints in
    // `AppStore.gather()`) all hit `.expired` around the same time - see
    // that property's comment for why the race is real, not hypothetical.
    private func invalidateSession() {
        Self.invalidationLock.lock()
        if Self.isInvalidated {
            Self.invalidationLock.unlock()
            return
        }
        Self.isInvalidated = true
        Self.invalidationLock.unlock()

        TokenStore.clear()
        Task { @MainActor in
            AppStore.shared.logout()
            ToastManager.shared.show("登录已过期，请重新登录", icon: "exclamationmark.triangle.fill")
        }
    }
}

actor AtomicTaskHolder {
    private var task: Task<Result<Void, Error>, Never>?

    func runOnce(_ body: @escaping () async throws -> Void) async throws {
        if let existing = task {
            let r = await existing.value
            if case .failure(let e) = r { throw e }
            return
        }
        let t: Task<Result<Void, Error>, Never> = Task { () -> Result<Void, Error> in
            do { try await body(); return .success(()) }
            catch { return .failure(error) }
        }
        task = t
        let result = await t.value
        task = nil
        if case .failure(let e) = result { throw e }
    }
}

