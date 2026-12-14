import SwiftUI
import Foundation


struct ControlRun: Identifiable {
    let id: Int
    var cmd: String
    var name: String
    var startedAt: String
    var taskId: String
    var status: String
    var progress: String
    var resultText: String
    var resultCls: String
    var handleCode: String = ""
    var finishTime: String = ""
}

@MainActor
final class CommandCenter: ObservableObject {
    static let shared = CommandCenter()

    private let store = AppStore.shared

    @Published private(set) var busy = false
    @Published private(set) var running: ControlRun?
    @Published private(set) var lastResult: ControlRun?


    private var runStartedAt = Date()

    @Published var showResult = false

    private var pollTask: Task<Void, Never>?

    private var sendTask: Task<Void, Never>?

    private var sendToken: UUID?

    // MARK: - Round 12: cold-start recovery for a command killed mid-flight
    //
    // `running` above is pure in-memory state. If the app process is
    // terminated by the system (not just suspended) between `send()`
    // getting a `taskId` back and `finish()` writing the outcome into
    // `commandHistory`, that in-flight state is gone for good - the car
    // may have actually executed the command, but the user sees no trace
    // of it on next launch. `pendingKey` persists just enough to let the
    // next cold start ask the server once, directly, what happened.
    private static let pendingKey = "carkeeper_pending_control_task"

    private struct PendingCommand: Codable {
        let taskId: String
        let cmd: String
        let name: String
        let startedAt: String
        let carId: String
    }

    private static let seq: () -> Int = {
        var n = 0
        let lock = NSLock()
        return { lock.lock(); n += 1; lock.unlock(); return n }
    }()

    private init() {}

    private func savePending(_ p: PendingCommand) {
        if let data = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(data, forKey: Self.pendingKey)
        }
    }

    private func clearPending() {
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
    }

    private func loadPending() -> PendingCommand? {
        guard let data = UserDefaults.standard.data(forKey: Self.pendingKey) else { return nil }
        return try? JSONDecoder().decode(PendingCommand.self, from: data)
    }

    func send(cmd: String, temperature: Int, pin: String, displayName: String) {
        guard !cmd.isEmpty, !busy, running == nil, !store.vehicle.carId.isEmpty else { return }
        busy = true
        runStartedAt = Date()
        let run = ControlRun(id: Self.seq(), cmd: cmd, name: displayName,
                             startedAt: VM.nowText(), taskId: "",
                             status: "run", progress: "", resultText: "", resultCls: "")
        running = run

        let token = UUID()
        sendToken = token
        sendTask = Task { @MainActor in
            do {
                let data = try await APIClient.shared.sendControlCommand(
                    cmd: cmd, carId: store.vehicle.carId,
                    pin: pin, temperature: temperature)
                if Task.isCancelled || store.isLoggedIn == false {
                    if sendToken == token { sendTask = nil; sendToken = nil }
                    return
                }
                let taskId = data.flatMap { ciString($0, ["TaskId", "taskId"]) } ?? ""
                if !taskId.isEmpty {
                    running?.taskId = taskId
                    savePending(PendingCommand(taskId: taskId, cmd: cmd, name: displayName,
                                               startedAt: run.startedAt,
                                               carId: store.vehicle.carId))
                    startPolling(taskId: taskId, run: run)
                } else {
                    finish(run, ok: false, text: "已提交",
                           desc: "服务端已受理，未收到车端确认", neutral: true)
                }
            } catch {
                if Task.isCancelled { if sendToken == token { sendTask = nil; sendToken = nil }; return }
                finish(run, ok: false, text: "执行失败", desc: error.localizedDescription)
            }
            if sendToken == token { sendTask = nil; sendToken = nil }
        }
    }

    /// Round 12：App 冷启动时调用一次。如果上次有一条"已发出但未确认终态"的
    /// 指令记录（说明之前 App 进程被系统终止，而不是正常挂起/恢复，`finish()`
    /// 从未跑到），这里直接向服务端补查一次最终状态——只查一次，不是重新开始
    /// 12 次轮询。查到终态（`CmdFinishTime` 非空或 `VM.controlOutcome` 有结果）
    /// 就补记一条 `commandHistory`；查不到（网络异常/数据已经过期/车端也没有
    /// 记录）就直接清掉这条记录，不让它永久卡住。
    func resumePendingIfAny() async {
        guard let pending = loadPending() else { return }
        defer { clearPending() }
        guard !pending.carId.isEmpty else { return }
        let r = await APIClient.shared.getControlInfo(carId: pending.carId, taskId: pending.taskId)
        guard let d = r.data else { return }
        let status = ciString(d, ["HandleStatus", "handleStatus", "Status", "status"]) ?? ""
        let handleCode = ciString(d, ["HandleCode", "handleCode"]) ?? ""
        let finishTime = ciString(d, ["CmdFinishTime", "cmdFinishTime"]) ?? ""
        let outcome = VM.controlOutcome(status: status, handleCode: handleCode)
        guard !finishTime.isEmpty || outcome != nil else { return }
        store.control.addCommandHistory(cmd: pending.cmd, name: pending.name,
                                        success: outcome == true,
                                        duration: 0,
                                        confirmed: outcome != nil)
    }


    private func startPolling(taskId: String, run: ControlRun) {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            var i = 0
            while !Task.isCancelled {
                i += 1
                let r = await APIClient.shared.getControlInfo(carId: store.vehicle.carId, taskId: taskId)
                // 403 不是瞬时错误：继续轮询 60 秒也只会拿到同一个拒绝（复核 NET-SEC-04）。
                if r.forbidden {
                    finish(run, ok: false, text: "无权限查询结果", desc: "账号权限不足，结果未确认",
                           neutral: true)
                    return
                }
                guard let d = r.data else {
                    running?.progress = "查询异常，重试中…（\(i)/12"
                    if i >= 12 {
                        finish(run, ok: false, text: "结果待确认", desc: "60 秒无终态",
                               neutral: true)
                        return
                    }
                    try? await Task.sleep(for: .seconds(5)); continue
                }
                let status = ciString(d, ["HandleStatus", "handleStatus", "Status", "status"]) ?? ""
                let desc = ciString(d, ["HandleStatusDesc", "handleStatusDesc", "Desc"]) ?? ""
                let handleCode = ciString(d, ["HandleCode", "handleCode"]) ?? ""
                let finishTime = ciString(d, ["CmdFinishTime", "cmdFinishTime"]) ?? ""

                let outcome = VM.controlOutcome(status: status, handleCode: handleCode)
                if !finishTime.isEmpty || outcome != nil {
                    finish(run,
                           ok: outcome == true,
                           text: VM.controlOutcomeText(outcome),
                           desc: desc.isEmpty ? (status.isEmpty ? "车端已回执" : status) : desc,
                           handleCode: handleCode, finishTime: finishTime,
                           neutral: outcome == nil)
                    return
                }
                running?.progress = "第 \(i) 次查询 · 车辆处理中"
                if i >= 12 {
                    finish(run, ok: false, text: "结果待确认", desc: "60 秒无终态",
                           neutral: true)
                    return
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }


    private func finish(
        _ run: ControlRun, ok: Bool, text: String,
        desc: String, handleCode: String = "",
        finishTime: String = "", neutral: Bool = false
    ) {
        pollTask?.cancel()
        pollTask = nil
        clearPending()
        let cls = neutral ? "na" : (ok ? "ok" : "bad")
        var newRun = run
        newRun.status = cls
        newRun.resultText = text
        newRun.resultCls = cls
        newRun.progress = desc
        newRun.handleCode = handleCode
        newRun.finishTime = finishTime.isEmpty ? VM.nowText() : finishTime
        lastResult = newRun
        running = nil
        busy = false
        store.control.addCommandHistory(cmd: run.cmd, name: run.name, success: ok,
                                duration: Date().timeIntervalSince(runStartedAt),
                                confirmed: !neutral)

        Task { @MainActor in
            let gen = store.currentGeneration
            if let ctrl = try? await APIClient.shared.getControl(carId: store.vehicle.carId) {
                store.saveCache(["control": ctrl], generation: gen)
            }
        }

        // Round 18: this used to be a plain `.result(ok)` - a timed-out,
        // unconfirmed outcome (`neutral == true`, `ok == false`) got the
        // exact same hard error buzz as a confirmed command failure, even
        // though the car may well have executed it; we just never heard
        // back in time. Grading this: confirmed success/failure keep the
        // success/error buzz, "still don't know" gets the lighter warning
        // one.
        if neutral {
            TokensHaptic.warning()
        } else {
            TokensHaptic.result(ok)
        }
        ToastManager.shared.show(ok ? "\(run.name)已完成" : "\(run.name)失败",
                                        icon: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
        // Round 4：这里原来对每一次指令——包括最常见的"锁车一下就成功"——都强制弹出
        // 这张详情 sheet（名称/错误码/发起时间/完成时间/任务 ID），用户必须多点一次
        // "完成"才能关掉，哪怕上面的 toast 已经说清楚了结果。这些字段在"执行记录"里
        // 本来就能展开看到（ControlHistoryCard 的 historyRow），不会丢信息。只在失败
        // 或结果不确定（neutral，即超时待确认）时才自动弹出，省掉成功路径上这一次
        // 多余的强制确认点击；失败/待确认时这张卡带的错误码和任务 ID 对排查有用，继续弹。
        showResult = cls != "ok"
    }


    func clearIfIdle() {
        if running != nil && pollTask == nil {
            running = nil
            busy = false
        }
    }

    func abandon() {
        sendTask?.cancel()
        sendTask = nil
        sendToken = nil
        pollTask?.cancel()
        pollTask = nil
        clearPending()
        running = nil
        busy = false
        showResult = false
    }
}
