import SwiftUI
import UIKit
import Observation
import Foundation
import CoreLocation

// MARK: - Round 3 note
//
// This file used to hold every piece of the app's state directly (cars,
// energy history, command history, trip history, parking points, PIN/
// biometric helpers, ...) behind one 600-line `@Observable` class. Round 2
// evaluated splitting that into per-domain sub-stores and declined,
// judging the ~15-Feature-file call-site surface too large to safely
// rewrite without a compiler (see round 2's section 4). Round 3 was told
// explicitly to stop treating "many call sites" as a reason not to do the
// real split, and to do it with more ripgrep cross-checking instead of a
// smaller change - so this file now really does decompose into six
// sub-stores (`CarKeeper/Stores/*.swift`): `VehicleStore`, `ChargeStore`,
// `ControlStore`, `LocationStore`, `TripStore`, `HealthStore`. `AppStore`
// itself is now a coordinator: it owns an instance of each sub-store,
// orchestrates the actions that legitimately cross domains (bootstrap,
// logout, fetching, writing the shared network cache, selecting a car),
// and keeps only the state that is genuinely session/coordinator-level
// (login state, the raw per-source cache + its timestamps, offline/
// network status, home-card ordering).
//
// Every one of the ~140 `store.xxx` call sites this split touches (across
// ~25 Feature files plus CarKeeperApp.swift, three top-level `Services/`
// files, and Services/API.swift) was found with ripgrep, migrated to the
// new `store.vehicle.xxx` / `store.charge.xxx` / ... path, and re-checked
// with another ripgrep pass afterwards to confirm the old bare form is
// gone. See REFACTOR_SUMMARY.md's round 3 section for the full map and
// the handful of deliberate exceptions (documented below and in the
// sub-store files) where a property stays on the coordinator on purpose.
//
// `caches` is kept as a *computed* property assembling the six sub-stores'
// individual raw-response slices back into the old `[String: Any?]`
// shape. This is not a half-measure: the actual storage for each key
// really did move to its owning sub-store (`charge.cache`, `control.cache`,
// `location.cache`/`location.pm25Cache`, `health.cache`,
// `trip.messagesCache`) - `caches` only still exists because three call
// sites genuinely need the full cross-domain dict: `RawDataSection.swift`
// (a debug raw-dump view that walks every source by design, see round 2's
// section 2.0), and `VM.energy`/`AN.summarize`/`VM.driveStatus`/
// `VM.bodyStatus`/`VM.comfortStatus`/`VM.locStatus` (pure Models functions
// that read more than one source at once and were NOT touched this round
// to avoid risking their existing test coverage in `PureLogicTests.swift`).
@MainActor
@Observable
final class AppStore: @unchecked Sendable {
    static let shared = AppStore()

    // MARK: - Sub-stores (the real split - see file header)
    let vehicle = VehicleStore()
    let charge = ChargeStore()
    let control = ControlStore()
    let location = LocationStore()
    let trip = TripStore()
    let health = HealthStore()
    let dev = DevStore()

    // MARK: - Core identity & session state (coordinator-level: these are
    // literally "is there a session, and whose" - not any one domain's)
    var isLoggedIn: Bool = false
    var phone: String = ""
    var user: [String: Any]? = nil

    /// Computed aggregate of the six sub-stores' raw caches - see the file
    /// header note for why this still exists and who still reads it.
    var caches: [String: Any?] {
        [
            "charge": charge.cache,
            "pm25": location.pm25Cache,
            "location": location.cache,
            "control": control.cache,
            "check": health.cache,
            "messages": trip.messagesCache
        ]
    }

    private var cacheTimes: [String: Date] = [:]

    // MARK: - Round 33: switch-car race guard
    //
    // `gather(carId:...)` fires 4-6 parallel requests for whichever car was
    // selected when it was called. If the user switches cars while that
    // batch is still in flight, the old batch's results must not land in
    // the (now different car's) cache after it resolves. `fetchGeneration`
    // is bumped every time the cache is invalidated (`clearCache()`, which
    // every car switch and logout already goes through); each fetch
    // captures it before awaiting the network and refuses to call
    // `saveCache` if the generation has moved on by the time it returns.
    private var fetchGeneration: Int = 0

    /// 只读访问，供 Feature 层在发起单源请求前捕获、并在写入前校验。
    var currentGeneration: Int { fetchGeneration }

    func cacheTime(_ key: String) -> Date? { cacheTimes[key] }

    private(set) var lastMissedSources: [String] = []

    /// 最近一轮抓取里被服务端 403 拒绝的源（权限/账号问题，不是网络问题）。
    private(set) var lastForbiddenSources: [String] = []

    // MARK: - Maintenance mileage keys live in Models/MaintenanceConstants.swift
    // (2026-12-14). They used to sit here because a Models-layer file read
    // them off the coordinator; they now live in the Models layer itself,
    // so the Models -> AppStore dependency disappears without introducing
    // a Models -> sub-store one.
    nonisolated static let currentMileageKey = "carkeeper_current_mileage"

    nonisolated static let selectedCarIdKey = "carkeeper_selected_car_id"

    nonisolated static let servicePriceEstimate: Int = 800
    static let majorServicePriceEstimate: Int = 2500

    // MARK: - Offline/UI focus state (coordinator-level network status)
    var isOfflineMode: Bool = false

    var networkStatus: NetworkStatus {
        if isOfflineMode { return .offline }
        // 403 的数据源不会进 lastMissedSources（那是离线判据），
        // 但“有源被拒”同样代表这一轮没取全，状态不能显示为在线。
        return lastMissedSources.isEmpty && lastForbiddenSources.isEmpty ? .online : .weak
    }

    // MARK: - Type aliases (bridge to Models/AppDomain; also used by the
    // six sub-store files, which live in the same module and reference
    // these the same way Features do)
    typealias HistoryEntry = CommandRecord
    typealias EnergyRecord = EnergySample
    typealias TripRecord = TripLog
    typealias ParkingPoint = ParkingMark
    typealias ParkingRecord = ParkingVisit
    typealias MapFocus = MapTarget
    typealias NetworkStatus = LinkStatus

    typealias OpenTrip = TripTracker.Open

    // MARK: - Init
    private init() {
        if let cfg = TokenStore.read(), !cfg.accessToken.isEmpty {
            isLoggedIn = true
            phone = cfg.mobile
        }
    }

    // MARK: - Bootstrap / session lifecycle
    private var preloadTask: Task<Void, Never>? = nil

    private var bootstrapTask: Task<BootstrapOutcome, Never>? = nil

    private var selectCarTask: Task<Void, Never>? = nil

    enum BootstrapOutcome: Equatable {
        case success
        case networkFailure
        case sessionExpired
    }

    @discardableResult
    func bootstrap() async -> BootstrapOutcome {
        if let running = bootstrapTask {
            return await running.value
        }
        let task = Task { await runBootstrap() }
        bootstrapTask = task
        let outcome = await task.value
        bootstrapTask = nil
        return outcome
    }

    private func runBootstrap() async -> BootstrapOutcome {
        let api = APIClient.shared
        do {
            let carsRes = try await api.getCars()
            let userRes = try await api.getUser()
            guard isLoggedIn, !Task.isCancelled else {
                return .networkFailure
            }
            vehicle.cars = carsRes
            if let u = userRes { user = u }
            let savedCarId = UserDefaults.standard.string(forKey: Self.selectedCarIdKey) ?? ""
            let picked = vehicle.cars.first { (CACar(FlexObject($0))?.carId ?? "") == savedCarId } ?? vehicle.cars.first
            if let first = picked {
                let id = CACar(FlexObject(first))?.carId ?? ""
                vehicle.car = first
                vehicle.carId = id
                HistoryStore.shared.bind(carId: id)
                CellHealthHistoryStore.shared.bind(carId: id)
                TyreHistoryStore.shared.bind(carId: id)
                if !savedCarId.isEmpty { UserDefaults.standard.set(id, forKey: Self.selectedCarIdKey) }
                preloadTask?.cancel()
                preloadTask = Task {
                    await fetchVehicleData()
                }
            }
            Task { await InsuranceManager.shared.syncReminders() }
            return .success
        } catch {
            let apiErr = error as? APIError
            if apiErr?.isAuthFailure == true || error.localizedDescription.contains("token expired") {
                Log.notice("bootstrap: token expired — forcing logout")
                let wasAlive = isLoggedIn
                logout()
                if wasAlive {
                    Task { @MainActor in
                        ToastManager.shared.show("登录已过期，请重新登录", icon: "exclamationmark.triangle.fill")
                    }
                }
                return .sessionExpired
            }
            Log.error("bootstrap: \(error.localizedDescription)")
            return .networkFailure
        }
    }

    func cancelPreload() {
        preloadTask?.cancel()
        preloadTask = nil
    }

    // MARK: - Data fetching & cache writes
    func fetchCore() async {
        guard !vehicle.carId.isEmpty else {
            return
        }
        let generation = fetchGeneration
        let results = await gather(carId: vehicle.carId, includeMessages: false, includeCheck: false)
        guard generation == fetchGeneration else {
            return
        }
        lastForbiddenSources = results.forbidden.sorted()
        saveCache(results.patch, forbidden: results.forbidden)
    }

    func fetchVehicleData() async {
        guard !vehicle.carId.isEmpty else {
            return
        }
        let generation = fetchGeneration
        let results = await gather(carId: vehicle.carId, includeMessages: true, includeCheck: true)
        guard generation == fetchGeneration else {
            return
        }
        lastForbiddenSources = results.forbidden.sorted()
        saveCache(results.patch, forbidden: results.forbidden)
    }

    func fetchMotion() async {
        guard !vehicle.carId.isEmpty else {
            return
        }
        let generation = fetchGeneration
        var patch: [String: Any?] = [:]
        patch["location"] = try? await APIClient.shared.getLocation(carId: vehicle.carId)
        guard generation == fetchGeneration else {
            return
        }
        saveCache(patch, declaresOffline: false)
    }

    @discardableResult
    func refreshCharge(recordingMiss: Bool = false) async throws -> Bool {
        guard !vehicle.carId.isEmpty else {
            return false
        }
        let generation = fetchGeneration
        let value = try await APIClient.shared.getCharge(carId: vehicle.carId)
        if value != nil || recordingMiss {
            saveCache(["charge": value], generation: generation)
        }
        return value != nil
    }

    @discardableResult
    func refreshControl(recordingMiss: Bool = false) async throws -> Bool {
        guard !vehicle.carId.isEmpty else {
            return false
        }
        let generation = fetchGeneration
        let value = try await APIClient.shared.getControl(carId: vehicle.carId)
        if value != nil || recordingMiss {
            saveCache(["control": value], generation: generation)
        }
        return value != nil
    }

    @discardableResult
    func refreshCheck(recordingMiss: Bool = false) async throws -> Bool {
        guard !vehicle.carId.isEmpty else {
            return false
        }
        let generation = fetchGeneration
        let value = try await APIClient.shared.getCarCheck(carId: vehicle.carId)
        if value != nil || recordingMiss {
            saveCache(["check": value], generation: generation)
        }
        return value != nil
    }

    @discardableResult
    func refreshLocation(recordingMiss: Bool = false) async throws -> Bool {
        guard !vehicle.carId.isEmpty else {
            return false
        }
        let generation = fetchGeneration
        let value = try await APIClient.shared.getLocation(carId: vehicle.carId)
        if value != nil || recordingMiss {
            saveCache(["location": value], generation: generation)
        }
        return value != nil
    }

    @discardableResult
    func refreshPm25(recordingMiss: Bool = false) async throws -> Bool {
        guard !vehicle.carId.isEmpty else {
            return false
        }
        let generation = fetchGeneration
        let value = try await APIClient.shared.getCarPm25(carId: vehicle.carId)
        if value != nil || recordingMiss {
            saveCache(["pm25": value], generation: generation)
        }
        return value != nil
    }

    @discardableResult
    func refreshMessages() async throws -> [MessageItem] {
        let generation = fetchGeneration
        let list = try await APIClient.shared.getMessages()
        if generation == fetchGeneration, !list.isEmpty {
            saveCache(["messages": list], generation: generation)
        }
        return MessageDecoder.decode(list, readSet: MessageReadState.load())
    }

    func controlInfo(carId: String, taskId: String) async -> ControlTaskStatus {
        let result = await APIClient.shared.getControlInfo(carId: carId, taskId: taskId)
        let data = result.data
        return ControlTaskStatus(
            succeeded: result.ok,
            hasData: result.ok && data != nil,
            status: ciString(data, ["HandleStatus", "handleStatus", "Status", "status"]) ?? "",
            detail: ciString(data, ["HandleStatusDesc", "handleStatusDesc", "Desc"]) ?? "",
            handleCode: ciString(data, ["HandleCode", "handleCode"]) ?? "",
            finishTime: ciString(data, ["CmdFinishTime", "cmdFinishTime"]) ?? "",
            forbidden: result.forbidden,
            message: result.msg)
    }

    func requestCaptcha(phone: String) async -> Data? {
        await APIClient.shared.getPicCode(phone: phone)
    }

    func sendSmsCode(phone: String, picCode: String) async -> SmsCodeOutcome {
        let result = await APIClient.shared.smsSend(phone: phone, picCode: picCode)
        return SmsCodeOutcome(succeeded: result.ok, noRecord: result.noRecord, message: result.msg)
    }

    func login(phone: String, smsCode: String, picCode: String) async throws -> String {
        try await APIClient.shared.login(phone: phone, smsCode: smsCode, picCode: picCode)
    }

    private func gather(carId: String, includeMessages: Bool, includeCheck: Bool) async
        -> (patch: [String: Any?], forbidden: Set<String>) {
        await withTaskGroup(of: (String, Any?, Bool).self) { group in
            let api = APIClient.shared
            group.addTask {
                do { return ("charge", try await api.getCharge(carId: carId), false) }
                catch { return ("charge", nil, (error as? APIError)?.forbidden ?? false) }
            }
            group.addTask {
                do { return ("pm25", try await api.getCarPm25(carId: carId), false) }
                catch { return ("pm25", nil, (error as? APIError)?.forbidden ?? false) }
            }
            group.addTask {
                do { return ("location", try await api.getLocation(carId: carId), false) }
                catch { return ("location", nil, (error as? APIError)?.forbidden ?? false) }
            }
            group.addTask {
                do { return ("control", try await api.getControl(carId: carId), false) }
                catch { return ("control", nil, (error as? APIError)?.forbidden ?? false) }
            }
            if includeMessages {
                group.addTask {
                    do { return ("messages", try await api.getMessages(), false) }
                    catch { return ("messages", nil, (error as? APIError)?.forbidden ?? false) }
                }
            }
            if includeCheck {
                group.addTask {
                    do { return ("check", try await api.getCarCheck(carId: carId), false) }
                    catch { return ("check", nil, (error as? APIError)?.forbidden ?? false) }
                }
            }
            var out: [String: Any?] = [:]
            var forbidden = Set<String>()
            for await (key, value, isForbidden) in group {
                out[key] = value
                if isForbidden { forbidden.insert(key) }
            }
            return (out, forbidden)
        }
    }

    /// Distributes `patch` into the sub-store that owns each key, then
    /// runs the same cross-domain follow-up work the old single-dict
    /// version did (history recording, trip ingestion, energy snapshot,
    /// offline-mode flag, the "did the car move" notification) - just
    /// reading/writing the sub-stores instead of one `caches` dict.
    func saveCache(_ patch: [String: Any?], declaresOffline: Bool = true,
                   generation: Int? = nil, forbidden: Set<String> = []) {
        if let generation, generation != fetchGeneration {
            Log.notice("saveCache: generation stale — dropping patch \(patch.keys)", .cache)
            // Stale 不等于失败：patch 里为 nil 的源确实失败了，这个事实与代际无关。
            // 只合并 nil 源，避免「切车/登出后的最后一轮失败」被整块丢弃后网络状态误报。
            if declaresOffline && isLoggedIn {
                var missed = Set(lastMissedSources)
                for (source, value) in patch where value == nil && !forbidden.contains(source) {
                    missed.insert(source)
                }
                lastMissedSources = missed.sorted()
            }
            return
        }
        if declaresOffline {
            // 按源合并，而不是用最新一次 patch 覆盖：一次成功不该抹掉
            // 另一个源仍在失败的事实（2026-12 审计 NET-9）。
            // 403 是权限问题，不是网络问题：它不算「缺源」，否则会把
            // 账号权限不足误判成断网（2026-12 复核 NET-SEC-03）。
            var missed = Set(lastMissedSources)
            for (source, value) in patch {
                if value == nil {
                    if forbidden.contains(source) {
                        missed.remove(source)
                    } else {
                        missed.insert(source)
                    }
                } else {
                    missed.remove(source)
                }
            }
            lastMissedSources = missed.sorted()
        }
        var changedSources = Set<String>()
        for (k, v) in patch {
            guard let v else { continue }
            switch k {
            case "charge": charge.cache = v as? [String: Any]
            case "pm25": location.pm25Cache = v as? [String: Any]
            case "location": location.cache = v as? [String: Any]
            case "control": control.cache = v as? [String: Any]
            case "check": health.cache = v as? [String: Any]
            case "messages": trip.messagesCache = v as? [[String: Any]]
            default: break
            }
            cacheTimes[k] = Date()
            changedSources.insert(k)
        }
        if changedSources.contains("charge") || changedSources.contains("control") {
            recordHistory()
        }
        if let msgs = patch["messages"] as? [[String: Any]] {
            let soc = CAChargeInfo(FlexObject(charge.cache))?.remainPower.map { Int($0) }
            let mileage = CAControlStatus(FlexObject(control.cache))?.totalOdometer.map { Int($0.rounded()) }
            let fallbackSoc = charge.energyHistory.last?.soc ?? 0
            trip.ingestEvents(msgs, carId: vehicle.carId, soc: soc, mileage: mileage,
                              fallbackSoc: fallbackSoc) { [weak self] loc, at, addr in
                self?.location.saveParkingLocation(loc, at: at, address: addr)
            }
        }
        if let chargeDict = patch["charge"] as? [String: Any] {
            // Truncating (not rounding) to match the pre-existing
            // `ciNumberInt` behavior this replaces (see round 2).
            let typedCharge = CAChargeInfo(FlexObject(chargeDict))
            let soc = typedCharge?.remainPower.map { Int($0) }
            let range = typedCharge?.remainedPowerMile.map { Int($0) }
            if let soc, let range {
                charge.recordEnergySnapshot(soc: soc, rangeKm: range)
            }
        }
        if declaresOffline {
            let anySuccess = patch.values.contains { $0 != nil }
            let anyNetworkMiss = patch.contains {
                $0.value == nil && !forbidden.contains($0.key)
            }
            if anySuccess {
                isOfflineMode = false
            } else if anyNetworkMiss && isLoggedIn {
                isOfflineMode = true
            }
        }
        if let loc = CACarLocation(FlexObject(patch["location"] as? [String: Any])),
           let lat = loc.lat, let lng = loc.lng {
            DriveTrace.shared.ingest(CLLocationCoordinate2D(latitude: lat, longitude: lng),
                                     moving: location.isCarMoving)
            if location.noteIfMoved(lat: lat, lng: lng) {
                NotificationCenter.default.post(name: .locationUpdated, object: nil)
            }
        }
    }

    // MARK: - History recording (derived from the caches, feeds
    // HistoryStore / ChargingStatusMonitor / MaintenanceReminderScheduler)
    private func recordHistory() {
        guard !vehicle.carId.isEmpty else {
            return
        }
        let e = VM.energy(caches, vehicle.car)
        let controlCache = control.cache

        let pow = VM.chargePowerKW(charge.cache, controlCache)

        HistoryStore.shared.record(socPct: e.socPct, charging: charge.isCharging, powerKW: pow)

        let monitorSOC = e.socKnown ? e.socPct : -1
        ChargingStatusMonitor.shared.observe(soc: monitorSOC, charging: charge.isCharging, powerKW: pow)

        // Round 11 addition: the same battery/control cache already used
        // above also drives the new cell-consistency and tyre-asymmetry
        // trends - see Models/Analysis+BatteryHealth.swift,
        // Models/Analysis+TyreHealth.swift, and the two History stores.
        let bm = batteryModel(caches)
        if let cell = bm.cellStats, let score = AN.cellConsistencyScore(cell.bars) {
            CellHealthHistoryStore.shared.record(score: score.score)
        }
        let typedControlForTyres = CAControlStatus(FlexObject(controlCache))
        if let asym = AN.tyreAsymmetry(lf: typedControlForTyres?.leftFrontTireTemperature,
                                       rf: typedControlForTyres?.rightFrontTireTemperature,
                                       lr: typedControlForTyres?.leftRearTireTemperature,
                                       rr: typedControlForTyres?.rightRearTireTemperature) {
            TyreHistoryStore.shared.record(diffC: asym.maxDiffC)
        }

        if let km = CAControlStatus(FlexObject(controlCache))?.totalOdometer, km > 0 {
            let intKm = Int(km.rounded())
            let previous = UserDefaults.standard.integer(forKey: Self.currentMileageKey)
            if vehicle.totalMileage != intKm { vehicle.totalMileage = intKm }
            if previous != intKm {
                UserDefaults.standard.set(intKm, forKey: Self.currentMileageKey)
                if let plan = vehicle.maintenancePlan(control: controlCache) {
                    Task { await MaintenanceReminderScheduler.shared.scheduleMaintenanceReminder(
                        lastServiceMileage: plan.last,
                        currentMileage: plan.current,
                        interval: plan.interval) }
                }
            }
        }
    }

    func clearCache() {
        // Round 33: bump the generation here (not in `selectCar`) so that
        // every caller of `clearCache()` - car switch, logout, and the
        // manual "clear cache" actions in DevView/PrivacyDashboardView -
        // consistently retires any fetch that was already in flight.
        fetchGeneration += 1
        charge.cache = nil
        location.cache = nil
        location.pm25Cache = nil
        control.cache = nil
        health.cache = nil
        trip.messagesCache = nil
        cacheTimes = [:]
        lastMissedSources = []
        lastForbiddenSources = []
        isOfflineMode = false
    }

    // MARK: - Home card ordering (coordinator-level: a cross-domain
    // layout preference, not any one domain's data)
    //
    // Round 34 note: ripgrep against every real `StackCard`'s id argument
    // in the project found zero overlap with `knownCardIds` below - the
    // real home/feature cards use ids like "body"/"comfort"/"tyre"/
    // "identity"/"photos"/... none of which match these 14 names. The
    // `cardOrder` setter is never called anywhere in the app either (only
    // `normalizeCardOrder` is exercised directly, by PureLogicTests). This
    // is leftover scaffolding for a drag-to-reorder home screen that was
    // never wired up to any real UI. PrivacyDashboardView used to surface
    // `cardOrder.count` as a "你有N个自定义卡片排序" stat, which Round 34
    // removed because it described a feature that doesn't exist. The
    // definitions below are kept (only `normalizeCardOrder`'s pure logic
    // is still covered by tests) rather than deleted, to keep this round's
    // change scoped to the privacy dashboard's inaccurate display.
    static let cardOrderKey = "carkeeper_home_card_order"

    static let knownCardIds: [String] = [
        "socHero", "driveMetrics", "carSelector", "quickControl", "domainCard",
        "realtimeEnergy", "sohDashboard", "driveMode", "batterySection", "vehicle2D",
        "tyreCard", "comfortCard", "carbonSavings", "locationCard"
    ]

    var cardOrder: [String] {
        get {
            Self.normalizeCardOrder(UserDefaults.standard.array(forKey: Self.cardOrderKey) as? [String],
                                    known: Self.knownCardIds)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.cardOrderKey) }
    }

    nonisolated static func normalizeCardOrder(_ saved: [String]?, known: [String]) -> [String] {
        guard let saved else { return known }
        var seen = Set<String>()
        let kept = saved.filter { known.contains($0) && seen.insert($0).inserted }
        let missing = known.filter { !kept.contains($0) }
        return kept + missing
    }

    // MARK: - Logout (coordinator-level: touches every sub-store)
    func logout() {
        cancelPreload()
        bootstrapTask?.cancel()
        bootstrapTask = nil
        selectCarTask?.cancel()
        selectCarTask = nil
        RefreshLoop.shared.stop()
        KeepAwake.shared.stop()
        MaintenanceReminderScheduler.shared.clearAllReminders()
        InsuranceReminderScheduler.shared.clearAllReminders()
        TokenStore.clear()
        UserDefaults.standard.removeObject(forKey: cacheStorageKey)
        UserDefaults.standard.removeObject(forKey: Self.selectedCarIdKey)
        control.deletePin()
        isLoggedIn = false
        phone = ""
        vehicle.cars = []
        vehicle.carId = ""
        vehicle.car = nil
        user = nil
        clearCache()
        trip.tripHistory = []
        trip.resetOpenTrip()
        charge.energyHistory = []
        control.commandHistory = []
        HistoryStore.shared.clear()
        CellHealthHistoryStore.shared.clear()
        TyreHistoryStore.shared.clear()
        RawLogStore.shared.clear()
        RouteService.shared.reset()
        WeatherService.shared.reset()
        DriveTrace.shared.reset()
        ChargingStatusMonitor.shared.reset()
        CommandCenter.shared.abandon()
        NavState.shared.currentToast = nil
        NavState.shared.pendingDeeplink = nil
        NavState.shared.pendingQuickAction = nil
        isOfflineMode = false
        location.parkingLocation = nil
        location.lastParkingTime = nil
        UserDefaults.standard.removeObject(forKey: MaintenanceConstants.lastServiceMileageKey)
        UserDefaults.standard.removeObject(forKey: "carkeeper_parking_time")
        MileageTracker.shared.clearAll()
        UserDefaults.standard.removeObject(forKey: "carkeeper_insurance_policies")
        InspectionCalendar.shared.resetAll()
        for key in ["carkeeper_parking_points", "carkeeper_processed_event_ids",
                    "carkeeper_maintenance_photos",
                    "carkeeper_current_mileage", "carkeeper_total_mileage",
                    "carkeeper_hist_cellhealth_v1", "carkeeper_hist_tyrediff_v1",
                    "carkeeper_pending_control_task",
                    "carkeeper_pin_fail_count", "carkeeper_pin_lock_until",
                    "serviceHistory", "emergency_contact",
                    "changan_read_message_ids",
                    "car_token_config", "car_data_cache",
                    "carkeeper_siri_feedback_pending", "carkeeper_siri_feedback_name",
                    "carkeeper_siri_feedback_success"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: .didLogout, object: nil)
    }

    // MARK: - Destructive clears (single implementation; see batch 1A)
    /// 「清除全部本地数据」：先删所有本机键，再走统一 teardown。
    /// 不再在 Feature 文件里维护第二份清理清单。
    func clearAllData() {
        let defaults = UserDefaults.standard
        // 前缀键 + 全部历史遗留名一起删，再走 logout 的 teardown。
        // 只按 `carkeeper_` 前缀扫会漏掉 `serviceHistory` / `emergency_contact` /
        // `changan_read_message_ids` / `car_token_config` / `car_data_cache`
        // 这些非前缀账号键（2026-12 复核 B1-CLEAR-2）。
        let legacyKeys: Set<String> = [
            "serviceHistory", "emergency_contact", "changan_read_message_ids",
            tokenStorageKey, cacheStorageKey,
        ]
        if let domain = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") {
            for key in domain.keys where key.hasPrefix("carkeeper_") || legacyKeys.contains(key) {
                defaults.removeObject(forKey: key)
            }
        }
        logout()
    }

    /// 「清除行程与能耗记录」：只清派生历史，不影响登录。
    /// 返回被清掉的条数，供调用方提示。
    @discardableResult
    func clearDerivedHistory() -> Int {
        let count = trip.tripHistory.count + charge.energyHistory.count
            + control.commandHistory.count
        trip.tripHistory = []
        trip.resetIngestion()
        DriveTrace.shared.reset()
        charge.energyHistory = []
        control.commandHistory = []
        HistoryStore.shared.clear()
        CellHealthHistoryStore.shared.clear()
        TyreHistoryStore.shared.clear()
        return count
    }

    // MARK: - Car selection (coordinator-level: a car switch invalidates
    // every other sub-store's cache, so this stays here rather than on
    // VehicleStore - see VehicleStore.select(_:)'s doc comment)
    func selectCar(_ idx: Int) {
        guard vehicle.select(idx) != nil else { return }
        clearCache()
        trip.tripHistory = []
        trip.resetOpenTrip()
        charge.energyHistory = []
        control.commandHistory = []
        HistoryStore.shared.bind(carId: vehicle.carId)
        CellHealthHistoryStore.shared.bind(carId: vehicle.carId)
        TyreHistoryStore.shared.bind(carId: vehicle.carId)
        ChargingStatusMonitor.shared.reset()
        DriveTrace.shared.reset()
        location.parkingLocation = nil
        location.lastParkingTime = nil
        location.parkingPoints = []
        selectCarTask?.cancel()
        selectCarTask = Task { await fetchVehicleData() }
    }
}
