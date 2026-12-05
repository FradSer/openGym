// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// A daily session count, capped visually at the legend's 3+ tier.
/// Exact counts remain in the date button's accessibility label and selection summary.
struct TrainingActivityMark: View {
    let count: Int

    private var height: CGFloat {
        switch count {
        case ...0: 2
        case 1: 8
        case 2: 15
        default: 22
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if count > 0 {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.tint)
                    .frame(width: 9, height: height)
            } else {
                Capsule()
                    .fill(.secondary)
                    .frame(width: 12, height: 2)
            }
        }
        .frame(width: 22, height: 22, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

struct TrainingActivityDayLabel: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let count: Int
    let selected: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(.tint)
                .opacity(selected ? 0.12 : 0)
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(contrast == .increased ? 1 : 0.45), lineWidth: 1)
                    }
                }
                .frame(width: 32, height: 32)
            TrainingActivityMark(count: count)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape([.interaction, .accessibility], .rect)
    }
}
