// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

// iPhone Duo support is deliberately additive and non-visual. A bare SwiftUI
// `TabView` is the entire app shell in every pose: the system docks its tab bar
// on the vertical edge, insets content from the hinge/camera, adapts to folding,
// rotation and Split View, and preserves selection and navigation state because
// `@State` lives outside any conditional. This was verified against
// `iOS/DuoReference/`, a zero-Duo-code SwiftUI app whose screenshots show the
// same right-docked vertical tab bar.
//
// This file adds only three things that do not change that default appearance:
//   1. an optional read-only external-display accessory (`sceneAccessory`),
//   2. first-party `reservedRegions` measurement expressed as standard
//      `safeAreaPadding` (no custom views, no hard-coded device sizes),
//   3. first-party modifiers that keep all tab items visible in a compressed
//      vertical toolbar.
// No custom sidebar, split `ArrangementView`, posture badge or floating chrome
// is rendered. Earlier builds replaced the `TabView` with a custom 2x3 grid on
// open poses, which hid the system vertical tab bar, and forced an
// `ArrangementView` split with a permanently empty detail pane on wide screens.

/// Adds spacing for measured reserved regions without custom chrome.
/// The system still owns hinge segmentation and content placement;
/// below iOS 27.1 the width stays zero and the standard safe area applies.
struct DuoReservedRegionPadding: ViewModifier {
    let width: CGFloat
    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.horizontal, width / 2)
            .safeAreaPadding(.vertical, width / 4)
    }
}

extension View {
    func duoReservedRegions(_ width: CGFloat) -> some View {
        modifier(DuoReservedRegionPadding(width: width))
    }

    /// First-party vertical-toolbar behavior. `.automatic` is the system
    /// default; `prefersTabBar` keeps all seven tab items visible when the
    /// vertical toolbar is compressed instead of dropping tabs for toolbar
    /// items. No custom navigation is introduced.
    @ViewBuilder func duoSystemTabBar() -> some View {
        if #available(iOS 27.1, *) {
            self.toolbarVerticalBehavior(.automatic)
                .toolbarVerticalCompressionBehavior(.prefersTabBar)
        } else { self }
    }

    /// Attaches the reserved-region reader only where the SDK supports it.
    /// Measure outside the padding modifier so applying its result does not
    /// change the coordinate space used to measure the reserved regions.
    @ViewBuilder func duoRegionReader(width: Binding<CGFloat>) -> some View {
        if #available(iOS 27.1, *) {
            self.background { DuoRegionReader(width: width) }
        } else { self }
    }
}

/// Reads live reserved regions without hard-coding device dimensions or a
/// hinge model. Only active regions are used; `width` stays 0 on the outer
/// display, where no fold or under-display camera is present.
@available(iOS 27.1, *)
struct DuoRegionReader: View {
    @Binding var width: CGFloat
    var body: some View {
        GeometryReader { _ in
            Color.clear
                .onGeometryChange(for: CGFloat.self) { proxy in
                    reservedWidth(proxy)
                } action: { newWidth in
                    width = newWidth
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private func reservedWidth(_ geometry: GeometryProxy) -> CGFloat {
        let active = (geometry.reservedRegions(kind: .division) + geometry.reservedRegions(kind: .occlusion))
            .filter(\.isActive)
        let division = active.filter { $0.kind == .division }
        let occlusion = active.filter { $0.kind == .occlusion }
        // A fold spans the display along its long axis. Only its thickness
        // and the margins across that thickness contribute to padding.
        let fold = division.map { region in
            let vertical = region.frame.width < region.frame.height
            let margins = vertical ? region.margins.leading + region.margins.trailing
                : region.margins.top + region.margins.bottom
            return max(min(region.frame.width, region.frame.height), margins)
        }.max() ?? 0
        let camera = occlusion.map { max($0.frame.width, $0.frame.height) + max($0.margins.leading, $0.margins.trailing) }.max() ?? 0
        return max(fold, camera)
    }
}

/// Optional supplementary content for an external display or AirPlay.
/// Only this accessory is read-only; the app remains interactive on either
/// built-in display, including while the Duo is closed.
@available(iOS 27.0, *)
struct DuoCoverAccessory: View {
    @Environment(TrainingStore.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("openGym", systemImage: "figure.strengthtraining.traditional")
                .font(.headline)
            if let active = store.backup?.active {
                Text(active.name).font(.title3.bold())
                Text("\(active.completedSetCount) 组已完成")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("在外屏查看；开始或完成训练请展开设备。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("暂无进行中的训练").font(.subheadline)
                Text("展开设备以开始训练。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background, ignoresSafeAreaEdges: .all)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Registers supplementary external-display content where supported.
    @ViewBuilder func duoCoverAccessory() -> some View {
        if #available(iOS 27.0, *) {
            self.sceneAccessory {
                ExternalNonInteractiveAccessory {
                    DuoCoverAccessory()
                }
            }
        } else { self }
    }
}
