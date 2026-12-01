import SwiftUI

// MARK: - Round 3 note
//
// Extracted out of `ControlView.swift`'s `presetScenesCard`/
// `onPresetScene`/`private struct PresetScene`. Also a pure render-plus-
// callback responsibility (no state of its own); `PresetScene` moves here
// as this type's own nested type instead of staying private to
// `ControlView`, since `ControlView` no longer needs it directly - it
// only ever passes the scene list through to this card and gets a
// selected scene back via `onSelect`.
//
// Round 9 redesign: this used to be a `DSGroup` of plain `DSRow`s - icon
// + title + subtitle + chevron, identical in shape to every settings list
// row in the app. A "scene" here is a single tap that fires a whole
// command, closer to a home-screen shortcut than a settings entry, so it
// now renders as a grid of icon-forward tiles (circular glyph badge on
// top, name, then the live note/status underneath) instead of a list.
struct ControlScenesCard: View {
    struct ScenePreset {
        let key: String
        let name: String
        let symbol: String
        let commands: [String]
        let temp: Int?
        let note: String
    }

    let scenes: [ScenePreset]
    let busy: Bool
    let running: ControlRun?
    let onSelect: (ScenePreset) -> Void

    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    private var disabled: Bool { busy || running != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.md) {
            DSSectionHeader(title: "一键场景",
                            trailing: disabled ? "执行中" : nil,
                            trailingCls: "acc")
            LazyVGrid(columns: columns, spacing: TokensSpacing.md) {
                ForEach(scenes, id: \.key) { scene in
                    sceneTile(scene)
                }
            }
            Text("每个场景一条指令，先验身份再发")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)
        }
        .accessibilityElement(children: .contain)
    }

    private func sceneTile(_ scene: ScenePreset) -> some View {
        Button {
            guard !disabled else { return }
            onSelect(scene)
        } label: {
            VStack(spacing: TokensSpacing.sm) {
                ZStack {
                    Circle()
                        .fill(TokensPalette.ambient.opacity(0.14))
                        .frame(width: 52, height: 52)
                    Image(safeSymbol: scene.symbol, fallback: "bolt.fill")
                        .font(TokensTypo.fixed(20, weight: .semibold))
                        .foregroundStyle(TokensPalette.ambient)
                }
                Text(scene.name)
                    .font(TokensTypo.footnote.weight(.semibold))
                    .foregroundStyle(TokensPalette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(disabled ? "执行中" : scene.note)
                    .font(TokensTypo.caption2)
                    .foregroundStyle(TokensPalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, TokensSpacing.md)
            // Round 17: 同心圆角，`minimum` 兜底到原来的 `TokensRadius.medium`。
            .background {
                ConcentricRectangle(corners: .concentric(minimum: .fixed(TokensRadius.medium)), isUniform: true)
                    .fill(TokensPalette.fillSubtle)
            }
            .opacity(disabled ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text("\(scene.name)，\(scene.note)"))
        .accessibilityAddTraits(.isButton)
    }
}
