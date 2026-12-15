import SwiftUI
import UIKit
import Combine
import LocalAuthentication


struct LoginView: View {
    @State private var phone: String = ""
    @State private var picCode: String = ""
    @State private var smsCode: String = ""
    @State private var captchaData: Data? = nil
    @State private var statusText: String = ""
    @State private var statusErr: Bool = false
    @State private var busy: Bool = false
    @State private var smsBtnDisabled: Bool = false
    @State private var smsBtnText: String = "获取验证码"
    @State private var countdown: Int = 0
    @State private var countdownTask: Task<Void, Never>? = nil
    @State private var biometricAvailable = false
    @State private var showBiometricPrompt = false

    private enum Field: Hashable { case phone, pic, sms }
    @FocusState private var focused: Field?

    private var phoneValid: Bool { phone.trimmingCharacters(in: .whitespaces).count >= 11 }
    private var canSubmit: Bool { phoneValid && !picCode.isEmpty && !smsCode.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TokensSpacing.xxl) {
                brand
                credentialsCard
                if !statusText.isEmpty {
                    DSNotice(kind: statusErr ? .error : .success, text: statusText)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                actions
                footer
            }
            .padding(.horizontal, TokensSpacing.page)
            .padding(.top, TokensSpacing.xxxl)
            .padding(.bottom, TokensSpacing.xxxl)
            .animation(TokensMotion.value, value: statusText)
        }
        // Round 10 redesign: the whole screen used to sit on the plain
        // `AppCanvas` background with zero visual identity of its own -
        // this is the very first screen most people see (after Splash/
        // Onboarding), so it should not read as a bare system form. A
        // soft accent-tinted glow anchored at the top (same radial-glow
        // language as `SplashView`'s brand badge and `GlassCard`'s
        // `accentWash`) gives the page a quiet sense of place without
        // introducing a new background treatment the rest of the app
        // doesn't already use.
        .background { loginGlow }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .onAppear { loadCaptcha(); checkBiometric() }
        .onDisappear { countdownTask?.cancel() }
        .alert("生物识别登录", isPresented: $showBiometricPrompt) {
            Button("取消", role: .cancel) { showBiometricPrompt = false }
            Button("确认登录") {
                Task { await biometricLogin() }
            }
        } message: {
            Text("使用 Face ID / Touch ID 快速登录")
        }
    }

    private var loginGlow: some View {
        RadialGradient(colors: [TokensPalette.accent.opacity(0.16), Color.clear],
                       center: .top, startRadius: 10, endRadius: 440)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }


    // Round 10 redesign: the brand block used to be three left-aligned
    // text lines with no graphic at all - the one screen in the app that
    // most needs to look considered had no badge, while Splash/Onboarding
    // (the two screens immediately before/after it in the first-run
    // flow) both use a glowing gradient circle + icon. Reusing that exact
    // badge language here (not inventing a new one) makes the three
    // screens read as one continuous brand moment instead of a jarring
    // "polished intro -> plain form" hand-off.
    private var brand: some View {
        VStack(spacing: TokensSpacing.md) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [TokensPalette.accent.opacity(0.32), Color.clear],
                                         center: .center, startRadius: 2, endRadius: 72))
                    .frame(width: 132, height: 132)
                Circle()
                    .fill(TokensPalette.heroGradient)
                    .frame(width: 68, height: 68)
                    .shadow(color: TokensPalette.accent.opacity(0.4), radius: 16, y: 8)
                Image(safeSymbol: "car.side.fill", fallback: "car.side.fill")
                    .font(TokensTypo.fixed(26, weight: .light))
                    .foregroundStyle(TokensPalette.labelOnTint)
                    .accessibilityHidden(true)
            }

            VStack(spacing: TokensSpacing.xs) {
                Text("长安车管家")
                    .font(TokensTypo.fixed(30, weight: .semibold))
                    .tracking(TokensTracking.title)
                    .foregroundStyle(TokensPalette.primary)
                Text("CHANGAN CONNECT")
                    .font(TokensTypo.caption)
                    .tracking(TokensTracking.label)
                    .foregroundStyle(TokensPalette.tertiary)
            }

            Text("登录后可以看位置、电量和续航。")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }


    // Round 10 redesign: previously a bare `DSGroup`/`DSGroupRow` list -
    // identical chrome to a plain settings list (see MineView's
    // `settingsGroups`, intentionally left that way because it IS a
    // settings list). Credentials on the one screen that gates the whole
    // app deserve more visual weight than a row of TextFields, so this
    // now sits inside the same elevated `GlassCard` used for every other
    // primary data surface (ControlView's cards, ChargeView's hero,
    // MapNowCard) - glass + ambient shadow + top highlight - with each
    // field upgraded to its own bordered, icon-led shell (`fieldShell`)
    // that lights up in the accent color while focused, instead of a bare
    // `TextField` sitting directly in a list row.
    private var credentialsCard: some View {
        GlassCard(accent: TokensPalette.accent, accentWash: 0.2) {
            VStack(alignment: .leading, spacing: TokensSpacing.lg) {
                DSSectionHeader(title: "登录信息")
                phoneField
                captchaField
                smsField
            }
        }
        .disabled(busy)
        .opacity(busy ? 0.7 : 1)
        .animation(TokensMotion.fade, value: busy)
    }

    private var phoneField: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.xs) {
            Text("手机号")
                .font(TokensTypo.caption)
                .foregroundStyle(TokensPalette.tertiary)
            HStack(spacing: TokensSpacing.sm) {
                fieldShell(icon: "phone.fill", isFocused: focused == .phone) {
                    TextField("11 位手机号", text: $phone).accessibilityLabel(Text("手机号"))
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .font(TokensTypo.subtitle)
                        .foregroundStyle(TokensPalette.primary)
                        .onChange(of: phone) { _, new in
                            if new.count > 11 { phone = String(new.prefix(11)) }
                        }
                        // Round 27: .phonePad 键盘本身没有回车键，submitLabel 在这种键盘上
                        // 不会显示任何东西，所以用键盘上方的工具条按钮承担"下一步"，
                        // 只改变焦点（$focused），不触发任何网络请求或校验。
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("下一步") { focused = .pic }
                            }
                        }
                }
                .focused($focused, equals: .phone)
                if phoneValid {
                    Image(safeSymbol: "checkmark.circle.fill", fallback: "checkmark.circle.fill")
                        .font(TokensTypo.fixed(17))
                        .foregroundStyle(TokensPalette.success)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
        }
        .animation(TokensMotion.press, value: phoneValid)
    }

    private var captchaField: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.xs) {
            Text("图形验证码")
                .font(TokensTypo.caption)
                .foregroundStyle(TokensPalette.tertiary)
            HStack(spacing: TokensSpacing.sm) {
                fieldShell(icon: "shield.lefthalf.filled", isFocused: focused == .pic) {
                    TextField("输入图中字符", text: $picCode).accessibilityLabel(Text("图形验证码"))
                        .font(TokensTypo.subtitle)
                        .foregroundStyle(TokensPalette.primary)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.next)
                        .onSubmit { focused = .sms }
                }
                .focused($focused, equals: .pic)
                captchaView
            }
        }
    }

    private var smsField: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.xs) {
            Text("短信验证码")
                .font(TokensTypo.caption)
                .foregroundStyle(TokensPalette.tertiary)
            HStack(spacing: TokensSpacing.sm) {
                fieldShell(icon: "message.fill", isFocused: focused == .sms) {
                    TextField("6 位数字", text: $smsCode).accessibilityLabel(Text("短信验证码"))
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .font(TokensTypo.subtitle)
                        .foregroundStyle(TokensPalette.primary)
                        // Round 27: .numberPad 同样没有回车键，键盘工具条给一个
                        // "完成"收起键盘，不影响 .textContentType(.oneTimeCode)
                        // 已经提供的系统短信验证码自动填充建议。
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("完成") { focused = nil }
                            }
                        }
                }
                .focused($focused, equals: .sms)
                smsRequestButton
            }
        }
    }

    // Round 10 redesign: shared shell for every credential field on this
    // screen - a filled, rounded rectangle with a leading glyph that
    // switches to the accent color and a brighter 1.6pt border while that
    // field holds focus. Replaces three copies of a bare `TextField`
    // sitting in a `DSGroupRow` with no visible field boundary at all.
    private func fieldShell<Content: View>(icon: String, isFocused: Bool,
                                           @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: TokensSpacing.sm) {
            Image(safeSymbol: icon, fallback: "circle")
                .font(TokensTypo.fixed(15, weight: .semibold))
                .foregroundStyle(isFocused ? TokensPalette.accent : TokensPalette.tertiary)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)
            content()
        }
        .padding(.horizontal, TokensSpacing.md)
        .frame(minHeight: TokensSize.button)
        .background {
            // Round 17: 同心圆角，`minimum` 兜底到原来的 `TokensRadius.medium`。
            ConcentricRectangle(corners: .concentric(minimum: .fixed(TokensRadius.medium)), isUniform: true)
                .fill(TokensPalette.fillSubtle)
        }
        .overlay {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(TokensRadius.medium)), isUniform: true)
                .stroke(isFocused ? TokensPalette.accent : TokensPalette.hairline,
                        lineWidth: isFocused ? 1.6 : TokensHair.border)
        }
        .animation(TokensMotion.press, value: isFocused)
    }

    @ViewBuilder
    private var captchaView: some View {
        let shape = RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous)
        if let data = captchaData, let captcha = UIImage(data: data) {
            Button { loadCaptcha() } label: {
                Image(uiImage: captcha)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 96, height: TokensSize.button)
                    .background { shape.fill(TokensPalette.fillSubtle) }
                    .overlay { shape.strokeBorder(TokensPalette.hairline, lineWidth: TokensHair.border) }
                    .clipShape(shape)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("图形验证码，点一下换一张"))
        } else {
            Button { loadCaptcha() } label: {
                Text(phone.isEmpty ? "先填手机号" : "取图失败 · 重试")
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(width: 96, height: TokensSize.button)
                    .background { shape.fill(TokensPalette.fillSubtle) }
                    .overlay { shape.strokeBorder(TokensPalette.hairline, lineWidth: TokensHair.border) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(phone.isEmpty)
        }
    }

    // Round 10 redesign: used to be a bare `Text` inside a `Button` with
    // no background at all - its tap target existed only via padding, and
    // nothing distinguished "idle, tappable" from "counting down,
    // disabled" besides a color swap on plain text. Now a filled capsule
    // (matching the weight of `DSPrimaryButtonStyle`'s pill shape, just
    // sized for inline use) that visibly turns from solid accent to a
    // dim, inert fill while disabled, with the digits swapping in with
    // monospaced digits so the countdown doesn't jitter the button width.
    private var smsRequestButton: some View {
        Button { sendSMS() } label: {
            Text(countdown > 0 ? "\(countdown)s" : smsBtnText)
                .font(TokensTypo.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(smsBtnDisabled ? TokensPalette.tertiary : TokensPalette.labelOnTint)
                .padding(.horizontal, TokensSpacing.md)
                .frame(minHeight: TokensSize.button)
                .frame(minWidth: 92)
                .background {
                    Capsule().fill(smsBtnDisabled ? TokensPalette.fillSubtle : TokensPalette.accent)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(smsBtnDisabled || phone.isEmpty || picCode.isEmpty)
        .animation(TokensMotion.press, value: smsBtnDisabled)
    }


    private var actions: some View {
        VStack(spacing: TokensSpacing.md) {
            Button { performLogin() } label: {
                HStack(spacing: TokensSpacing.sm) {
                    if busy { ProgressView().tint(TokensPalette.labelOnTint) }
                    Text(busy ? "登录中…" : "登录")
                }
            }
            .buttonStyle(DSPrimaryButtonStyle())
            .disabled(busy || !canSubmit)
            .opacity(canSubmit ? 1 : 0.45)

            if biometricAvailable && hasStoredCredential {
                Button { showBiometricPrompt = true } label: {
                    Label("用 Face ID 登录", systemImage: "faceid")
                }
                .buttonStyle(DSSecondaryButtonStyle())
                .disabled(busy)
            }

            if !canSubmit {
                Text(loginBlocker())
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.tertiary)
            }
        }
    }

    private func loginBlocker() -> String {
        if !phoneValid { return "填满 11 位手机号才能登录" }
        if picCode.isEmpty { return "还需要图形验证码" }
        return "还需要短信验证码"
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            DSDivider()
            Text("登录走长安车联网；密码不保存，控制 PIN 存在本机。"
                 + "退出登录会清除令牌。")
                .font(TokensTypo.caption)
                .foregroundStyle(TokensPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }


    private func showStatus(_ msg: String, isErr: Bool) {
        statusText = msg
        statusErr = isErr
        // Round 10 redesign: every status flip (SMS sent, SMS failed,
        // login failed, session expired, network hiccup) used to be a
        // silent text/color swap - no feedback at all if the screen
        // wasn't being watched closely. `TokensHaptic.result` is the same
        // success/error buzz already used for toasts elsewhere (DevView's
        // cache-clear confirmation, command results), so the login flow's
        // state transitions now match the tactile feedback language the
        // rest of the app already established.
        TokensHaptic.result(!isErr)
    }

    private func startCountdown() {
        countdown = 60
        smsBtnDisabled = true
        smsBtnText = "\(countdown)s"
        countdownTask?.cancel()
        countdownTask = Task {
            while !Task.isCancelled, countdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                countdown -= 1
                smsBtnText = countdown > 0 ? "\(countdown)s" : "获取验证码"
                if countdown == 0 { smsBtnDisabled = false }
            }
        }
    }

    private func loadCaptcha() {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task {
            if let data = await APIClient.shared.getPicCode(phone: trimmed) {
                captchaData = data
            }
        }
    }

    private func sendSMS() {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !picCode.isEmpty else {
            showStatus("请填写手机号和图形验证码", isErr: true)
            return
        }
        Task {
            let r = await APIClient.shared.smsSend(phone: trimmed, picCode: picCode)
            if r.ok {
                showStatus(r.msg, isErr: false)
                startCountdown()
            } else if r.noRecord {
                loadCaptcha()
                picCode = ""
                showStatus("验证码已刷新，请重新输入", isErr: false)
            } else {
                showStatus(r.msg, isErr: true)
            }
        }
    }

    private func performLogin() {
        let trimmedPhone = phone.trimmingCharacters(in: .whitespaces)
        guard !trimmedPhone.isEmpty, !smsCode.isEmpty, !picCode.isEmpty else {
            showStatus("请填写手机号与两个验证码", isErr: true)
            return
        }
        busy = true
        statusText = ""
        Task { [trimmedPhone, smsCode, picCode] in
            do {
                _ = try await APIClient.shared.login(phone: trimmedPhone,
                                                     smsCode: smsCode,
                                                     picCode: picCode)
                // Round 7 arbitration: this used to set `isLoggedIn = true`
                // and fire-and-forget `bootstrap()` right after the SMS
                // login call succeeded, silently dropping the outcome -
                // unlike `biometricLogin()` just below, which awaits the
                // same `bootstrap()` and surfaces `.sessionExpired`/
                // `.networkFailure` with a status message. A flaky network
                // right after login meant the user got dropped onto an
                // empty map shell (no cars, no profile) with zero
                // explanation. Also fixed: `AppStore.shared.phone` was
                // assigned the untrimmed `phone` instead of `trimmedPhone`,
                // the value actually used to authenticate.
                AppStore.shared.phone = trimmedPhone
                let outcome = await AppStore.shared.bootstrap()
                switch outcome {
                case .success:
                    AppStore.shared.isLoggedIn = true
                case .sessionExpired:
                    showStatus("登录凭证已失效，请重新登录", isErr: true)
                case .networkFailure:
                    showStatus("网络异常，请稍后重试", isErr: true)
                }
            } catch {
                showStatus(error.localizedDescription, isErr: true)
            }
            busy = false
        }
    }

    private func checkBiometric() {
        biometricAvailable = AppStore.shared.control.canUseBiometric()
        guard biometricAvailable, AppStore.shared.control.hasBiometricSetup, hasStoredCredential else { return }
        showBiometricPrompt = true
    }

    private var hasStoredCredential: Bool {
        guard let cfg = TokenStore.read() else { return false }
        return !cfg.refreshToken.isEmpty || !cfg.accessToken.isEmpty
    }

    private func biometricLogin() async {
        guard hasStoredCredential else {
            showStatus("没有可用的登录凭证，请用短信验证码登录", isErr: true)
            return
        }
        let success = await AppStore.shared.control.authenticateWithBiometrics(reason: "验证身份以登录账号")
        guard success else {
            showStatus("验证失败，请用短信验证码登录", isErr: true)
            return
        }
        let outcome = await AppStore.shared.bootstrap()
        switch outcome {
        case .success:
            AppStore.shared.isLoggedIn = true
        case .sessionExpired:
            showStatus("登录凭证已失效，请用短信验证码登录", isErr: true)
        case .networkFailure:
            showStatus("网络异常，请稍后重试", isErr: true)
        }
    }
}
