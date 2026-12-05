// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Renders the upstream SVG geometry without changing its paths or proportions.
struct BodyMapDiagram: View {
    let bodyStyle: String
    let back: Bool
    var muscles: Set<String> = []
    var selected: String?
    var compact = false
    var onSelect: ((String) -> Void)?

    var body: some View {
        if let diagram = BodyMapGeometry.diagram(body: bodyStyle, back: back) {
            GeometryReader { geometry in
                let bounds = diagram.viewBox
                let scale = min(geometry.size.width / bounds.width, geometry.size.height / bounds.height)
                let offset = CGPoint(x: (geometry.size.width - bounds.width * scale) / 2,
                                     y: (geometry.size.height - bounds.height * scale) / 2)
                let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                 tx: offset.x - bounds.minX * scale,
                                                 ty: offset.y - bounds.minY * scale)
                ZStack {
                    ForEach(BodyMapGeometry.inertIDs, id: \.self) { id in
                        if let path = diagram.paths[id] {
                            path.applying(transform)
                                .fill(.primary.opacity(compact ? 0.34 : 0.18))
                                .overlay {
                                    path.applying(transform).stroke(.background,
                                        style: StrokeStyle(lineWidth: (compact ? 3 : 2.5) * scale, lineJoin: .round))
                                }
                        }
                    }
                    ForEach(BodyMapGeometry.muscleIDs, id: \.self) { id in
                        if let path = diagram.paths[id] {
                            let highlighted = muscles.contains(id) || selected == id
                            path.applying(transform)
                                .fill(highlighted ? Color.accentColor : Color.primary.opacity(compact ? 0.26 : 0.11))
                                .overlay {
                                    path.applying(transform).stroke(selected == id ? AnyShapeStyle(.primary) : AnyShapeStyle(.background),
                                        style: StrokeStyle(lineWidth: (selected == id ? 7 : compact ? 3 : 2.5) * scale, lineJoin: .round))
                                }
                        }
                    }
                }
                .contentShape(.rect)
                .onTapGesture { location in
                    guard let onSelect, scale > 0 else { return }
                    let point = CGPoint(x: (location.x - offset.x) / scale + bounds.minX,
                                        y: (location.y - offset.y) / scale + bounds.minY)
                    if let id = BodyMapGeometry.muscleIDs.first(where: { diagram.paths[$0]?.contains(point) == true }) {
                        onSelect(id)
                    }
                }
            }
            .aspectRatio(diagram.viewBox.width / diagram.viewBox.height, contentMode: .fit)
            .allowsHitTesting(onSelect != nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(back ? Text("背面") : Text("正面"))
            .accessibilityIdentifier("bodymap.\(bodyStyle == "female" ? "female" : "male").\(back ? "back" : "front")")
        } else {
            ContentUnavailableView("bodymap.unavailable", systemImage: "figure.stand")
        }
    }
}
