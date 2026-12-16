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
    static let shared = CommandCenter(store: .shared)

    private let store: AppStore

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
    // of it on next launch. `ControlPendingStore` persists just enough to
    // let the next cold start ask the server once, directly, what happened.

    private static let seq: () -> Int = {
        var n = 0
        let lock = NSLock()
        return { lock.lock(); n += 1; lock.unlock(); return n }
    }()

    init(store: AppStore) {
        self.store = store
    }

    private func savePending(_ p: PendingCommand) {
        ControlPendingStore.save(p)
    }

    private func clearPending() {
        ControlPendingStore.clear()
    }

    private func loadPending() -> PendingCommand? {
        ControlPendingStore.load()
    }

    func send(cmd: String, temperature: Int, pin: String, displayName: String) {
        guard !cmd.isEmpty, !busy, running == nil, !store.vehicle.carId.isEmpty else { return }
        let carId = store.vehicle.carId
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
                let receipt = try await CommandService.submit(
                    cmd: cmd, carId: carId,
                    pin: pin, temperature: temperature)
                if Task.isCancelled || store.isLoggedIn == false {
                    if sendToken == token { sendTask = nil; sendToken = nil }
                    return
                }
                let taskId = receipt.taskId
                if !taskId.isEmpty {
                    running?.taskId = taskId
                    savePending(PendingCommand(taskId: taskId, cmd: cmd, name: displayName,
                                               startedAt: run.startedAt,
                                               carId: carId))
                    startPolling(taskId: taskId, run: run, carId: carId)
                } else {
                    finish(run, ok: false, text: "已提交",
                           desc: "服务端已受理，未收到车端确认", neutral: true)
                }
            } catch {
                if Task.isCancelled { if sendToken == token { sendTask = nil; sendToken = nil }; return }
                let unknown = Retryable.isNetworkError(error)
                finish(run, ok: false, text: unknown ? "结果待确认" : "执行失败",
                       desc: error.localizedDescription, neutral: unknown)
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
        guard !pending.carId.isEmpty else {
            clearPending()
            return
        }
        let r = await store.controlInfo(carId: pending.carId, taskId: pending.taskId)
        guard r.succeeded || r.forbidden else {
            return
        }
        clearPending()
        guard r.hasData else {
            return
        }
        let outcome = VM.controlOutcome(status: r.status, handleCode: r.handleCode)
        guard !r.finishTime.isEmpty || outcome != nil else { return }
        store.control.addCommandHistory(cmd: pending.cmd, name: pending.name,
                                        success: outcome == true,
                                        duration: 0,
                                        confirmed: outcome != nil)
    }


    private func startPolling(taskId: String, run: ControlRun, carId: String) {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            var i = 0
            while !Task.isCancelled {
                i += 1
                let r = await store.controlInfo(carId: carId, taskId: taskId)
                // 403 不是瞬时错误：继续轮询 60 秒也只会拿到同一个拒绝（复核 NET-SEC-04）。
                if r.forbidden {
                    finish(run, ok: false, text: "无权限查询结果", desc: "账号权限不足，结果未确认",
                           neutral: true)
                    return
                }
                guard r.hasData else {
                    running?.progress = "查询异常，重试中…（\(i)/12"
                    if i >= 12 {
                        finish(run, ok: false, text: "结果待确认", desc: "60 秒无终态",
                               neutral: true)
                        return
                    }
                    try? await Task.sleep(for: .seconds(5)); continue
                }

                let outcome = VM.controlOutcome(status: r.status, handleCode: r.handleCode)
                if !r.finishTime.isEmpty || outcome != nil {
                    finish(run,
                           ok: outcome == true,
                           text: VM.controlOutcomeText(outcome),
                           desc: r.detail.isEmpty ? (r.status.isEmpty ? "车端已回执" : r.status) : r.detail,
                           handleCode: r.handleCode, finishTime: r.finishTime,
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
            try? await store.refreshControl()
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
        let toastIcon: String
        if ok {
            toastIcon = "checkmark.circle.fill"
        } else if neutral {
            toastIcon = "exclamationmark.triangle.fill"
        } else {
            toastIcon = "xmark.circle.fill"
        }
        ToastManager.shared.show(ok ? "\(run.name)已完成" : (neutral ? "\(run.name)结果待确认" : "\(run.name)失败"),
                                 icon: toastIcon)
        // Round 4：这里原来对每一次指令——包括最常见的"锁车一下就成功"——都强制弹出
        // 这张详情 sheet（名称/错误码/发起时间/完成时间/任务 ID），用户必须多点一次
        // "完成"才能关掉，哪怕上面的 toast 已经说清楚了结果。这些字段在"执行记录"里
        // 本来就能展开看到（ControlHistoryCard 的 historyRow），不会丢信息。只在失败
        // 或结果不确定（neutral，即超时待确认）时才自动弹出，省掉成功路径上这一次
        // 多余的强制确认点击；失败/待确认时这张卡带的错误码和任务 ID 对排查有用，继续弹。
        showResult = cls != "ok"
    }


    func clearIfIdle() {
        if running != nil && pollTask == nil && sendTask == nil {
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
