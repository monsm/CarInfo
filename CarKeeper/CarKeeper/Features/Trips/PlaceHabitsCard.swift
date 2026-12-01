import SwiftUI
import CoreLocation

// MARK: - Round 11 follow-up (data-mining UI hookup)
//
// `AN.placeHabits` (Models/Analysis+Habits.swift) has been live since
// round 11 - it clusters `LocationStore.parkingHistory` the same way the
// map's "常停之地" hotspots already do, then adds a time-of-day/weekday
// pattern on top (`PlaceHabit.patternText`, e.g. "常在 07:00-08:00、
// 17:00-18:00 到访 · 工作日为主") - but nothing ever called it from the
// Features tree. This is the production home the file's own header
// comment named: a "常去地点" card on the 出行 (Trips) page, right next to
// the existing `hotspotsBand` ("常停之地") card it extends, since both
// read the same `parkingHistory` clustering and a driver looking at one
// is looking at the other.
//
// Round 14 addition: this card used to simply not exist in the page when
// `habits` was empty (see TripsEventsView.journeyCards) - a driver whose
// parking spots haven't repeated yet had no way to learn the feature was
// there and quietly accumulating, rather than missing or broken. It now
// always renders, with an honest empty state when there is nothing to
// show yet. No fabricated progress fraction is attached to that empty
// state: `AN.clusterGroupIndices` (Models/Analysis+Habits.swift) only
// ever returns groups that already reached its ≥2-visits-within-~80m
// threshold - it does not expose how close a single-visit spot is to
// that threshold - so there is no real ratio to compute here, only the
// threshold itself, which the empty-state copy states honestly instead
// of inventing a percentage.
struct PlaceHabitsCard: View {
    let habits: [PlaceHabit]
    /// Whether `LocationStore.parkingHistory` has ever recorded a
    /// parking spot at all. Lets the empty state tell "the car has never
    /// been parked anywhere yet" apart from "it has, but no single spot
    /// has repeated enough times yet" - two different real conditions
    /// that deserve two different honest messages.
    var hasParkingHistory: Bool = true

    var body: some View {
        Group {
            if habits.isEmpty {
                emptyState
            } else {
                habitsList
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var habitsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(habits.prefix(10).enumerated()), id: \.element.id) { idx, habit in
                DSGroupRow(showsSeparator: idx < min(habits.count, 10) - 1) {
                    habitRow(habit)
                }
            }
        }
        // Round 17: 同心圆角，`minimum` 兜底到原来的 `TokensRadius.medium`。
        .clipShape(.rect(corners: .concentric(minimum: .fixed(TokensRadius.medium)), isUniform: true))
    }

    @ViewBuilder
    private var emptyState: some View {
        if hasParkingHistory {
            DSTrendEmpty(icon: "mappin.and.ellipse",
                         title: "正在发现你的常去地点",
                         message: "常停 2 次以上会被认出，并显示常去时段。")
        } else {
            DSTrendEmpty(icon: "mappin.and.ellipse",
                         title: "还没有停车记录",
                         message: "用车、熄火停好后，这里会慢慢认出你常去的地方。")
        }
    }

    private func habitRow(_ habit: PlaceHabit) -> some View {
        HStack(alignment: .top, spacing: TokensSpacing.sm) {
            Image(safeSymbol: "mappin.circle.fill", fallback: "mappin.circle.fill")
                .font(TokensTypo.fixed(15))
                .foregroundStyle(TokensPalette.accent)
                .frame(width: TokensSize.iconColumn, alignment: .center)
                .padding(.top, TokensSpacing.xxs)
            VStack(alignment: .leading, spacing: TokensSpacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.sm) {
                    Text(habit.address)
                        .font(TokensTypo.subheadline)
                        .foregroundStyle(TokensPalette.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: TokensSpacing.sm)
                    Text("\(habit.visits) 次")
                        .font(TokensTypo.dataSmall)
                        .foregroundStyle(TokensPalette.secondary)
                }
                Text(habit.patternText)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("最近到访 \(MapSpineData.agoText(habit.lastVisit))")
                    .font(TokensTypo.caption2)
                    .foregroundStyle(TokensPalette.tertiary)
            }
        }
        .padding(.vertical, TokensSpacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(habit.address)，到访 \(habit.visits) 次，\(habit.patternText)"))
    }
}
