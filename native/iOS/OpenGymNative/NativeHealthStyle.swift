// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Category colors describe recorded content; interactive controls retain the user's tint.
enum NativeHealthTone: Equatable {
    case training, strength, progress, body, plans, library, saved, settings, neutral

    var color: Color {
        switch self {
        case .training: .orange
        case .strength: .blue
        case .progress: .purple
        case .body: .teal
        case .plans: .indigo
        case .library: .cyan
        case .saved: .green
        case .settings: .blue
        case .neutral: .secondary
        }
    }
}

struct NativeHealthIcon: View {
    let systemName: String
    var tone: NativeHealthTone = .training
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: size * 0.54, weight: .semibold))
            .foregroundStyle(tone.color)
            .frame(width: size, height: size)
            .background(tone.color.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

/// A decorative SF Symbol, with the localized radiance requested by the reference brief.
struct NativeHealthHero: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let systemName: String
    var tone: NativeHealthTone = .training
    var size: CGFloat = 104

    var body: some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: size * 0.68, weight: .semibold))
            .foregroundStyle(tone.color.gradient)
            .shadow(color: tone.color.opacity(reduceTransparency ? 0 : 0.2),
                    radius: size * 0.14, x: 0, y: size * 0.08)
            .frame(width: size, height: size)
            .background {
                if !reduceTransparency {
                    RadialGradient(colors: [tone.color.opacity(0.18), tone.color.opacity(0.04), .clear],
                                   center: .center, startRadius: 0, endRadius: size * 0.85)
                        .frame(width: size * 1.8, height: size * 1.8)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Opaque data surface. The wash is a bounded graphic, never a glass backdrop.
struct NativeHealthCardBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var tone: NativeHealthTone = .neutral

    var body: some View {
        ZStack {
            scheme == .dark ? Color(white: 0.11) : Color.white
            if !reduceTransparency, tone != .neutral {
                RadialGradient(colors: [tone.color.opacity(scheme == .dark ? 0.15 : 0.085), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 220)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct NativeHealthCard: ViewModifier {
    let tone: NativeHealthTone
    func body(content: Content) -> some View {
        content.background(NativeHealthCardBackground(tone: tone))
            .clipShape(RoundedRectangle(cornerRadius: 24))
    }
}

extension View {
    func nativeHealthCard(_ tone: NativeHealthTone = .neutral) -> some View {
        modifier(NativeHealthCard(tone: tone))
    }

    /// Apply inside an action's label so the visible padding is also interactive.
    func nativeActionTarget() -> some View {
        frame(minWidth: 44, minHeight: 44)
            .contentShape(.interaction, Rectangle())
            .contentShape(.accessibility, Rectangle())
    }
}

/// Keep related actions together while allowing the user's largest text sizes.
struct NativeActionRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder let content: Content

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout { content }
    }
}

struct NativeHealthSectionLabel: View {
    let title: LocalizedStringKey
    let systemName: String
    var tone: NativeHealthTone = .training

    var body: some View {
        HStack(spacing: 8) {
            NativeHealthIcon(systemName: systemName, tone: tone, size: 26)
            Text(title).font(.headline).foregroundStyle(Color.primary)
        }
        .textCase(nil)
    }
}

struct NativeHealthMetric: View {
    let title: LocalizedStringKey
    let value: String
    var unit: String? = nil
    let systemName: String
    var tone: NativeHealthTone = .training

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(title).foregroundStyle(.primary)
            } icon: {
                Image(systemName: systemName).foregroundStyle(tone.color)
            }
            .font(.subheadline.weight(.semibold))
            Text(value).font(.title.bold()).monospacedDigit()
                .foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            if let unit { Text(NativeLocalization.lookup(unit)).font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
