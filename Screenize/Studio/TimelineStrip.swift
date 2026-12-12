import SwiftUI

struct TimelineStrip: View {
    @ObservedObject var model: StudioModel
    private var span: Double { max(model.duration, Scenario.duration(model.steps), 1) }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                trackLabel("Script", "list.number", Ink.mint, .script)
                trackLabel("Camera", "viewfinder", Ink.violet, .camera)
                trackLabel("Video", "film", Ink.blue, .edit)
            }
            .padding(.top, 28)
            GeometryReader { proxy in
                let scale = max(proxy.size.width, 1) / span
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        for row in 0...2 {
                            let bounds = CGRect(x: 0, y: 28 + CGFloat(row) * 36, width: size.width, height: 30)
                            context.fill(Path(roundedRect: bounds, cornerRadius: 5), with: .color(Ink.surface))
                        }
                        let interval = max(1, (span / max(2, size.width / 76)).rounded(.up))
                        for tick in stride(from: 0.0, to: span, by: interval) {
                            let x = tick * scale
                            let label = Text(String(format: "%02d:%02d", Int(tick) / 60, Int(tick) % 60))
                                .font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                            if x + 33 < size.width { context.draw(label, at: CGPoint(x: x, y: 11), anchor: .leading) }
                            context.fill(Path(CGRect(x: x, y: 21, width: 1, height: 109)), with: .color(Ink.border))
                        }
                        for step in model.steps {
                            block(&context, x: step.at * scale, row: 0, width: max(4, step.length * scale),
                                  color: step.needsText ? Ink.coral : Ink.mint, label: step.kind.rawValue)
                        }
                        for shot in model.plan.automatic + model.plan.manual {
                            block(&context, x: shot.start * scale, row: 1, width: (shot.end - shot.start) * scale,
                                  color: Ink.violet, label: String(format: "%.1f×", shot.zoom))
                        }
                        var cursor = 0.0
                        for (index, clip) in (model.take?.edit.clips ?? []).enumerated() {
                            block(&context, x: cursor * scale, row: 2, width: clip.duration * scale,
                                  color: index == model.selectedClip ? Ink.blue : Ink.blue.opacity(0.55),
                                  label: "\(index + 1)  ·  " + String(format: "%.2g×", clip.rate))
                            cursor += clip.duration
                        }
                    }
                    Rectangle().fill(.white).frame(width: 1.5, height: 134).offset(x: model.position * scale)
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 8)
                        .offset(x: model.position * scale - 4)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    model.halt()
                    let time = value.location.x / scale
                    model.seek(time)
                    if value.location.y >= 100 {
                        var cursor = 0.0
                        for (index, clip) in (model.take?.edit.clips ?? []).enumerated() {
                            cursor += clip.duration
                            if cursor > time { model.selectedClip = index; break }
                        }
                        model.inspector = .edit
                    } else if value.location.y >= 64 {
                        model.inspector = .camera
                    } else if value.location.y >= 28 {
                        model.inspector = .script
                    }
                })
            }
        }
        .frame(height: 134)
        .padding(16)
    }

    private func trackLabel(_ title: String, _ icon: String, _ color: Color, _ inspector: Inspector) -> some View {
        Button { model.inspector = inspector } label: {
            Label(title, systemImage: icon).font(.caption.weight(.medium)).foregroundStyle(color)
                .frame(width: 72, height: 30, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private func block(_ context: inout GraphicsContext, x: Double, row: Int, width: Double, color: Color, label: String) {
        let bounds = CGRect(x: x, y: 28 + Double(row) * 36, width: max(2, width - 1.5), height: 30)
        let shape = Path(roundedRect: bounds, cornerRadius: min(bounds.width / 2, 5))
        context.fill(shape, with: .color(color.opacity(0.26)))
        context.stroke(shape, with: .color(color.opacity(0.7)), lineWidth: 1)
        if width > 68 {
            let text = Text(label).font(.system(size: 10, weight: .medium)).foregroundColor(.white)
            context.draw(text, at: CGPoint(x: x + 7, y: bounds.midY), anchor: .leading)
        }
    }
}
