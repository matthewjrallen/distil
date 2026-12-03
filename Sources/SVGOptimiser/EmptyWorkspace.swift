import SwiftUI

struct EmptyWorkspace: View {
    let model: WorkspaceModel
    let dropping: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 520
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.workspace.name).font(.system(size: 26, weight: .semibold))
                            .lineLimit(1)
                        if model.workspace.isProject && !model.workspace.notes.isEmpty {
                            Text(model.workspace.notes).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    if !compact { Label("Local processing", systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary) }
                }.padding(.horizontal, 3)
                ZStack {
                    let tint = Color.accentColor
                    RoundedRectangle(cornerRadius: 18)
                        .fill(tint.opacity(dropping ? 0.14 : scheme == .dark ? 0.065 : 0.038))
                    DotField(tint: tint)
                        .opacity(dropping ? 0.30 : 0.16)
                        .mask {
                            RadialGradient(colors: [.black, .black.opacity(0.2), .clear],
                                           center: UnitPoint(x: 0.5, y: 0.38), startRadius: 7, endRadius: 370)
                        }
                        .clipShape(.rect(cornerRadius: 18))
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(tint.opacity(dropping ? 0.95 : 0.29),
                                      style: StrokeStyle(lineWidth: dropping ? 2 : 1, dash: [5, 5]))
                    VStack(spacing: 13) {
                        VectorMark(active: dropping).frame(width: 150, height: 121).padding(.bottom, 1)
                        VStack(spacing: 7) {
                            Text(dropping ? "Release to import" : "Drop SVG files here")
                                .font(.system(size: compact ? 27 : 31, weight: .semibold))
                                .accessibilityAddTraits(.isHeader)
                            Text("Add individual SVGs, multiple files, or folders.")
                                .font(.callout)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Button { model.addFiles() } label: { Label("Add Files…", systemImage: "plus") }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                            Button("Paste SVG") { model.paste() }.buttonStyle(.bordered).controlSize(.large)
                        }.padding(.top, 5)
                        presetMenu.padding(.top, 2)
                    }
                    .padding(15)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("SVG file drop area")
            }
            .padding(compact ? 16 : 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var presetMenu: some View {
        Menu {
            ForEach(model.preferences.presets) { preset in
                Button(preset.name) { model.applyPreset(preset) }
            }
        } label: {
            Label(model.workspace.presetName, systemImage: "slider.horizontal.3")
                .font(.caption.weight(.medium))
                .padding(.vertical, 2)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background {
            if #available(macOS 26, *), !reduceTransparency {
                Capsule().fill(.clear).glassEffect(.regular, in: .capsule)
            } else if reduceTransparency {
                Capsule().fill(Color(nsColor: .controlBackgroundColor))
            } else { Capsule().fill(.regularMaterial) }
        }
        .help("Default optimisation preset")
    }
}

private struct DotField: View {
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let interval = 16.0
            var dots = Path()
            for x in stride(from: size.width.truncatingRemainder(dividingBy: interval) / 2, to: size.width, by: interval) {
                for y in stride(from: 9.0, to: size.height, by: interval) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.7, height: 1.7))
                }
            }
            context.fill(dots, with: .color(tint))
        }.accessibilityHidden(true)
    }
}

private struct VectorMark: View {
    let active: Bool
    @Environment(\.colorScheme) private var scheme
    private var accent: Color { Color.accentColor }

    var body: some View {
        Canvas { context, size in
            let frame = CGRect(x: 12, y: 9, width: size.width - 24, height: size.height - 18)
            let background = Path(roundedRect: frame, cornerRadius: 18)
            context.fill(background, with: .linearGradient(
                Gradient(colors: [accent.opacity(scheme == .dark ? 0.25 : 0.10), accent.opacity(0.025)]),
                startPoint: frame.origin, endPoint: CGPoint(x: frame.maxX, y: frame.maxY)))
            context.stroke(background, with: .color(accent.opacity(0.29)), lineWidth: 1)
            let a = CGPoint(x: 39, y: 79)
            let b = CGPoint(x: 111, y: 43)
            let c = CGPoint(x: 62, y: 28)
            let d = CGPoint(x: 86, y: 94)
            var controls = Path()
            controls.move(to: a); controls.addLine(to: c)
            controls.move(to: b); controls.addLine(to: d)
            context.stroke(controls, with: .color(accent.opacity(0.46)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            var curve = Path()
            curve.move(to: a)
            curve.addCurve(to: b, control1: c, control2: d)
            context.stroke(curve, with: .color(accent), style: StrokeStyle(lineWidth: active ? 4 : 3, lineCap: .round))
            for point in [c, d] {
                context.fill(Path(ellipseIn: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)),
                             with: .color(accent.opacity(0.7)))
            }
            for point in [a, b] {
                let square = Path(roundedRect: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9), cornerRadius: 1.8)
                context.fill(square, with: .color(Color(nsColor: .windowBackgroundColor)))
                context.stroke(square, with: .color(accent), lineWidth: 1.5)
            }
        }.accessibilityHidden(true)
    }
}
