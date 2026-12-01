import SwiftUI
import UIKit


struct ACStepperView: View {
    @Environment(\.dismiss) private var dismiss
    // Round 5 arbitration：全项目没有任何地方响应"减弱动态效果"，这里的数字弹簧
    // 动画是审计证据里明确点名的一处。
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var temp: Int
    @State private var tempDisplayCount = 0

    // Round 7 arbitration: lets ControlCommandFlow clear its `pending`/
    // `request` state when the user genuinely cancels here, instead of
    // only relying on the sheet's implicit dismiss (which also fires on
    // the success path when `stage` moves on to .pin/.biometric and would
    // wrongly wipe state that's still needed for `fire()`).
    var onCancel: (() -> Void)? = nil

    init(initialTemp: Binding<Int>, onCancel: (() -> Void)? = nil) {
        _temp = State(initialValue: initialTemp.wrappedValue)
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: TokensSpacing.lg) {
            Capsule().fill(TokensPalette.secondary.opacity(0.4)).frame(width: 40, height: 5)
            VStack(spacing: TokensSpacing.xs) {
                Text("空调温度").font(TokensTypo.title)
                Text("17 – 33 ℃").font(TokensTypo.caption).foregroundStyle(TokensPalette.secondary)
            }
            // Round 9 redesign: this used to be a bare "[-] 72pt digit [+]"
            // row - a plain number with no sense of where it sits in the
            // 17-33℃ range. Wrapping the digit in a `DSRing` gauge turns
            // it into a real thermostat dial (progress = position within
            // the allowed range), with the tint itself sliding from cool
            // to warm as the set temperature rises, so the dial's color
            // alone communicates "cooling" vs "heating" before you even
            // read the number.
            HStack(spacing: TokensSpacing.xl) {
                tempButton("minus", canDo: temp > 17) { temp -= 1 }
                DSRing(progress: tempProgress, tint: tempTint,
                       size: 148, lineWidth: 14, gapDegrees: 120,
                       showsTicks: true, tickCount: 16) {
                    VStack(spacing: 0) {
                        Text("\(tempDisplayCount)")
                            .font(TokensTypo.display(52))
                            .foregroundStyle(tempTint)
                            .contentTransition(.numericText())
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text("℃").font(TokensTypo.caption).foregroundStyle(TokensPalette.secondary)
                    }
                }
                tempButton("plus", canDo: temp < 33) { temp += 1 }
            }
            .padding(.vertical, TokensSpacing.sm)
            Button {
                NotificationCenter.default.post(name: .tempConfirmed, object: temp)
                dismiss()
            } label: {
                Text("确定").font(TokensTypo.headline)
            }
            .buttonStyle(DSPrimaryButtonStyle())
            .padding(.horizontal, TokensSpacing.sm)
            Button("取消") { onCancel?(); dismiss() }
                .font(TokensTypo.caption).foregroundStyle(TokensPalette.secondary)
        }
        .padding(TokensSpacing.xxl)
        .presentationDetents([.medium])
        .presentationDragIndicator(.hidden)
        .onAppear {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2)
                          : .spring(response: 0.65, dampingFraction: 0.65, blendDuration: 0.9)) {
                tempDisplayCount = temp
            }
        }
        .onChange(of: temp) { _, newTemp in
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2)
                          : .spring(response: 0.5, dampingFraction: 0.65, blendDuration: 0.6)) {
                tempDisplayCount = newTemp
            }
        }
    }

    private var tempProgress: Double {
        max(0, min(1, Double(temp - 17) / 16.0))
    }

    private var tempTint: Color {
        TokensPalette.mix(TokensPalette.info, toward: TokensPalette.warning, tempProgress)
    }

    private func tempButton(_ sym: String, canDo: Bool, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Image(safeSymbol: sym + ".circle.fill", fallback: sym + ".circle.fill")
                .font(TokensTypo.display(42))
                .foregroundStyle(canDo ? TokensPalette.ambient : TokensPalette.track)
                .frame(width: TokensSize.tap, height: TokensSize.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canDo)
        .accessibilityLabel(Text(sym == "plus" ? "升高空调温度" : "降低空调温度"))
    }
}
