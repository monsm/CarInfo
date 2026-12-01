
import SwiftUI

struct PrivacySection: View {
    private let store = AppStore.shared
    @State private var showClearConfirm = false
    @State private var showClearHistoryConfirm = false
    // Round 30：App 启动/前台恢复锁的开关，和下面「生物识别验证控车指令」
    // 是两个独立的 `@AppStorage` key，互不影响——见 CarKeeperApp.swift。
    @AppStorage("carkeeper_app_lock_enabled") private var appLockEnabled = false

    private var dataCategories: [(title: String, items: [(name: String, size: String, type: String)])] {
        [
        (
            title: "位置数据",
            items: [
                ("停车位置", "≈ 64B", "定位服务"),
                ("行驶轨迹", "≈ 2KB/次", "定位服务"),
                ("历史位置", "\(store.trip.tripHistory.count) 条记录", "本机")
            ]
        ),
        (
            title: "车辆数据",
            items: [
                ("SOC 采样", "\(store.charge.energyHistory.count) 条", "本机"),
                ("行程记录", "\(store.trip.tripHistory.count) 条", "本机"),
                ("控制命令", "\(store.control.commandHistory.count) 条", "本机"),
                ("维保记录", "累计 \(store.vehicle.totalMileage) km", "本机")
            ]
        ),
        (
            title: "账户数据",
            items: [
                ("登录凭证", "钥匙串", "生物识别保护"),
                ("生物识别", store.control.hasBiometricSetup ? "已启用" : "未启用", "钥匙串"),
                ("设备 ID", "随机", "本机")
            ]
        ),
        (
            title: "设置偏好",
            items: [
                ("夜间模式", UserDefaults.standard.object(forKey: "carkeeper_force_dark_mode") != nil ? "自定义" : "跟随系统",
                 "本机"),
                // Round 34: removed a "卡片排序" row that read
                // `store.cardOrder.count` - that mechanism's 14 known
                // card ids match none of the project's real `StackCard`
                // ids and its setter is never called, so the row always
                // showed a misleading "14 个自定义" that no user ever set.
                ("语言", Locale.current.language.languageCode?.identifier ?? "zh", "本机"),
                ]
        )
    ]
    }

    private var totalRecords: Int {
        store.charge.energyHistory.count + store.trip.tripHistory.count + store.control.commandHistory.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.lg) {
            DSSectionHeader(title: "隐私与数据", trailing: "本机 \(totalRecords) 条")

            ForEach(dataCategories, id: \.title) { category in
                PrivacyCategorySection(category: category)
            }

            DSGroup(title: "离开本机的数据",
                    footer: "天气只给两位小数的经纬度，两处都不带车辆标识。") {
                DSGroupRow {
                    DSRow(icon: "car.fill", title: "长安车联网",
                          subtitle: "只在你用这些功能时")
                }
                DSGroupRow(showsSeparator: false) {
                    DSRow(icon: "cloud.sun.fill", title: "Open-Meteo（天气实况）",
                          subtitle: "车的位置（两位小数）")
                }
            }

            // Round 5 arbitration：原来“生物识别”只在上面的账户数据列表里显示
            // “已启用/未启用”的只读状态，但 ControlStore.hasBiometricSetup 全仓库
            // 没有任何写入点——用户无论怎么点都找不到地方把它变成“已启用”，是一处
            // 死状态。这里补一个真正能生效的开关，接入 ControlCommandFlow.gate()
            // 已有的判断分支。
            DSGroup(title: "安全",
                    footer: store.control.canUseBiometric()
                        ? "控车指令确认：可用 Face ID 代替控车码。"
                        + "打开 App 时需要验证：冷启动或切回时先验证"
                        + "设备生物识别关闭后自动失效，不会把人锁住。"
                        : "此设备不支持生物识别，暂不能开启。") {
                DSGroupRow(showsSeparator: false) {
                    Toggle(isOn: biometricBinding) {
                        Label("生物识别验证控车指令", systemImage: "faceid")
                            .font(TokensTypo.subheadline)
                            .foregroundStyle(TokensPalette.primary)
                    }
                    .tint(TokensPalette.ambient)
                    .disabled(!store.control.canUseBiometric())
                }
                // Round 30：这一条和上面「控车指令确认」共用同一个
                // canUseBiometric() 可用性判断，但写入的是另一个独立开关
                // （`carkeeper_app_lock_enabled`），分别控制两件不同的事——
                // 一个是「控车前要不要验证」，这个是「打开/回到 App 要不要
                // 验证」。全仓库零入口能把 App 整体锁起来，这里补上。
                DSGroupRow(showsSeparator: false) {
                    Toggle(isOn: $appLockEnabled) {
                        Label("打开 App 时需要验证", systemImage: "lock.shield")
                            .font(TokensTypo.subheadline)
                            .foregroundStyle(TokensPalette.primary)
                    }
                    .tint(TokensPalette.ambient)
                    .disabled(!store.control.canUseBiometric())
                }
            }

            DSGroup(title: "清除", footer: "清除后无法恢复，本机没有云端副本。") {
                DSGroupRow {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("清除全部本地数据", systemImage: "trash.fill")
                            .font(TokensTypo.subheadline.weight(.semibold))
                            .foregroundStyle(TokensPalette.error)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                DSGroupRow(showsSeparator: false) {
                    Button {
                        showClearHistoryConfirm = true
                    } label: {
                        Label("清除行程与能耗记录", systemImage: "arrow.triangle.clockwise")
                            .font(TokensTypo.subheadline.weight(.semibold))
                            .foregroundStyle(TokensPalette.error)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .alert("清除全部本地数据", isPresented: $showClearConfirm) {
            Button("清除所有数据", role: .destructive) {
                store.clearAllData()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除本机记录与车辆绑定，并退出登录，不可撤销。")
        }
        .alert("清除行程与能耗记录", isPresented: $showClearHistoryConfirm) {
            Button("清除行程与能耗记录", role: .destructive) {
                let n = store.trip.tripHistory.count + store.charge.energyHistory.count
                    + store.control.commandHistory.count
                store.trip.tripHistory = []
                store.charge.energyHistory = []
                store.control.commandHistory = []
                TokensHaptic.result(true)
                ToastManager.shared.show("已清除 \(n) 条记录", icon: "checkmark.circle.fill")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除行程、能耗与控制历史，不影响登录状态，不可撤销。")
        }
    }

    private var biometricBinding: Binding<Bool> {
        Binding(get: { store.control.hasBiometricSetup },
                set: { store.control.hasBiometricSetup = $0 })
    }
}

struct PrivacyCategorySection: View {
    let category: (title: String, items: [(name: String, size: String, type: String)])

    var body: some View {
        DSGroup(title: category.title) {
            ForEach(Array(category.items.enumerated()), id: \.offset) { _, item in
                DSGroupRow {
                    HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.md) {
                        Text(item.name)
                            .font(TokensTypo.subheadline)
                            .foregroundStyle(TokensPalette.primary)
                        Spacer(minLength: TokensSpacing.sm)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(item.size)
                                .font(TokensTypo.dataSmall)
                                .foregroundStyle(TokensPalette.secondary)
                            Text(item.type)
                                .font(TokensTypo.caption2)
                                .foregroundStyle(TokensPalette.tertiary)
                        }
                    }
                }
            }
        }
    }
}

extension AppStore {
    func clearAllData() {
        let defaults = UserDefaults.standard
        if let domain = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") {
            for key in domain.keys where key.hasPrefix("carkeeper_") || key == tokenStorageKey {
                defaults.removeObject(forKey: key)
            }
        }
        for key in ["carkeeper_hist_cellhealth_v1", "carkeeper_hist_tyrediff_v1"] {
            defaults.removeObject(forKey: key)
        }

        TokenStore.clear()
        control.deletePin()

        isLoggedIn = false
        phone = ""
        vehicle.cars = []
        vehicle.carId = ""
        vehicle.car = nil
        user = nil
        charge.energyHistory = []
        trip.tripHistory = []
        control.commandHistory = []
        clearCache()

        NotificationCenter.default.post(name: .didLogout, object: nil)
    }
}
