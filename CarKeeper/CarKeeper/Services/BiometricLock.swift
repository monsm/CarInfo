
import SwiftUI
import LocalAuthentication
import UIKit

struct BiometricLockOverlay: View {
    @Binding var isAuthenticated: Bool
    var onCancel: (() -> Void)? = nil
    var allowPasscode: Bool = false
    @State private var errorMessage: String?
    @State private var showUnlock = false

    var body: some View {
        ZStack {
            TokensPalette.scrim.opacity(0.6)
                .ignoresSafeArea()

            DSCard(padding: TokensSpacing.lg, radius: TokensRadius.large) {
                VStack(spacing: TokensSpacing.lg) {
                    lockIcon

                    Text("需要身份验证")
                        .font(TokensTypo.title2)
                        .foregroundStyle(TokensPalette.primary)

                    Text(errorMessage ?? defaultHintText)
                        .font(TokensTypo.body)
                        .foregroundStyle(TokensPalette.secondary)
                        .multilineTextAlignment(.center)

                    Button {
                        authenticate()
                    } label: {
                        Label("解锁", systemImage: "faceid")
                    }
                    .buttonStyle(DSPrimaryButtonStyle())

                    if let onCancel {
                        Button("取消", action: onCancel)
                            .font(TokensTypo.footnote)
                            .foregroundStyle(TokensPalette.secondary)
                    }
                }
                .frame(maxWidth: 320)
            }
            .frame(maxWidth: 320)
        }
        .ignoresSafeArea()
    }

    private var lockIcon: some View {
        Image(systemName: "faceid")
            .font(TokensTypo.fixed(60))
            .foregroundStyle(TokensPalette.ambient)
            .symbolEffect(.bounce)
            .accessibilityHidden(true)
    }

    private var defaultHintText: String {
        allowPasscode ? "请使用 Face ID、Touch ID 或设备密码验证身份" : "请使用 Face ID 或 Touch ID 验证身份"
    }

    private func authenticate() {
        let context = LAContext()
        var error: NSError?
        let biometricsOnly = !allowPasscode
        let canEvaluate = biometricsOnly
            ? context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
            : context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        guard canEvaluate else {
            errorMessage = allowPasscode ? "此设备没有可用的验证方式" : "此设备不支持生物识别"
            return
        }
        context.evaluatePolicy(
            biometricsOnly ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication,
            localizedReason: "验证身份以访问敏感信息"
        ) { success, authError in
            DispatchQueue.main.async {
                if success {
                    isAuthenticated = true
                    errorMessage = nil
                } else {
                    errorMessage = authError?.localizedDescription ?? "验证失败"
                }
            }
        }
    }
}

enum AppLock {
    static func isAvailable() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }
}
