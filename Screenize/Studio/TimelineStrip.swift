import SwiftUI

struct TimelineStrip: View {
    @ObservedObject var model: StudioModel
    @State private var magnification = 1.0

    private var span: Double { max(model.duration, Scenario.duration(model.steps), 1) }
    private var clips: [Clip] { model.take?.edit.clips ?? [] }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text("Timeline").font(.headline)
                Spacer()
                Button { magnification = 1 } label: { Label("Fit Timeline", systemImage: "arrow.left.and.right") }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Fit timeline to window")
                Slider(value: $magnification, in: 1...8) {
                    Text("Timeline scale")
                } minimumValueLabel: { Image(systemName: "minus.magnifyingglass") }
                maximumValueLabel: { Image(systemName: "plus.magnifyingglass") }
                .labelsHidden().controlSize(.small).frame(width: 142).foregroundStyle(.secondary)
            }.frame(height: 28)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    trackLabel(.edit, title: "Video", icon: "film", color: .accentColor, height: 48)
                    trackLabel(.camera, title: "Camera", icon: "viewfinder", color: .purple, height: 28)
                    trackLabel(.script, title: "Script", icon: "list.number", color: .teal, height: 28)
                }
                .padding(.top, 26)
                GeometryReader { proxy in
                    let width = max(1, proxy.size.width * magnification)
                    ScrollView(.horizontal) {
                        tracks(width: width, scale: width / span).frame(width: width, height: 138)
                    }
                }
            }.frame(height: 138)
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 14)
    }

    private func trackLabel(_ pane: Inspector, title: String, icon: String, color: Color, height: CGFloat) -> some View {
        Button { model.show(pane) } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).frame(width: 15).foregroundStyle(color)
                Text(title)
            }
            .font(.callout.weight(.medium)).frame(width: 72, height: height, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show \(pane.rawValue) inspector")
    }

    private func tracks(width: CGFloat, scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Ruler(duration: span, steps: model.steps, plan: model.plan)
            Filmstrip(url: model.take.flatMap(model.mediaURL), clips: clips, selection: model.selectedClip,
                      scale: scale).offset(y: 26)
            PlayheadMarker(clock: model.playhead, scale: scale)
                .accessibilityAdjustableAction { direction in
                    model.seek(model.position + (direction == .increment ? 0.1 : -0.1))
                }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { event in
            let time = event.location.x / scale
            if model.playing { model.halt() }
            model.preparePlayback()
            model.seek(time)
            switch event.startLocation.y {
            case 26..<78:
                if let location = ClipPosition.resolve(time, in: clips) { model.selectedClip = location.index }
            default: break
            }
        }.onEnded { event in
            switch event.startLocation.y {
            case 26..<78: model.show(.edit)
            case 78..<110: model.show(.camera)
            case 110...: model.show(.script)
            default: break
            }
        })
    }
}

private struct PlayheadMarker: View {
    @ObservedObject var clock: Playhead
    let scale: Double

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(.red).frame(width: 1.5, height: 135).offset(y: 3)
            Image(systemName: "bookmark.fill").font(.system(size: 13)).foregroundStyle(.red)
        }
        .frame(width: 12).offset(x: clock.time * scale - 6)
        .accessibilityElement(children: .ignore).accessibilityLabel("Playhead")
        .accessibilityValue(clock.time.timecode)
    }
}

private struct Filmstrip: View {
    let url: URL?
    let clips: [Clip]
    let selection: Int
    let scale: Double

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(clips.enumerated()), id: \.offset) { index, clip in
                let width = clip.duration * scale
                let count = min(32, max(1, Int((width / 76).rounded())))
                HStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { slot in
                        let fraction = (Double(slot) + 0.5) / Double(count)
                        SourceStill(url: url, time: clip.start + fraction * (clip.end - clip.start), size: 200)
                            .frame(width: width / Double(count), height: 48)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if width > 62 {
                        Text("\(index + 1)" + (clip.rate == 1 ? "" : String(format: " · %.2g×", clip.rate)))
                            .font(.caption2.weight(.medium)).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.65), in: Capsule()).padding(5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(index == selection ? Color.accentColor : .secondary,
                                                                   lineWidth: index == selection ? 2.5 : 1)
                }
                .frame(width: width, height: 48).clipped()
            }
        }
    }
}

private struct Ruler: View {
    let duration: Double
    let steps: [Step]
    let plan: CameraPlan

    var body: some View {
        Canvas { context, size in
            let scale = size.width / duration
            for (offset, height) in [(26, 48), (78, 28), (110, 28)] {
                let bounds = CGRect(x: 0, y: CGFloat(offset), width: size.width, height: CGFloat(height))
                context.fill(Path(roundedRect: bounds, cornerRadius: 5), with: .color(.secondary.opacity(0.09)))
            }
            let interval = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1_800, 3_600, 7_200, 21_600]
                .first { Double($0) * scale > 56 } ?? 86_400
            for tick in stride(from: 0.0, to: duration, by: Double(interval) / 4) {
                let x = tick * scale
                let major = tick.truncatingRemainder(dividingBy: Double(interval)) == 0
                if major && x + 35 < size.width {
                    let label = Text(tick.shortTime).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                    context.draw(label, at: CGPoint(x: x + 3, y: 9), anchor: .leading)
                }
                let rect = CGRect(x: x, y: major ? 15 : 20, width: 1, height: major ? 9 : 4)
                context.fill(Path(rect), with: .color(.secondary.opacity(0.7)))
            }
            for shot in plan.automatic {
                block(&context, x: shot.start * scale, y: 78, width: (shot.end - shot.start) * scale,
                      color: .purple, label: String(format: "%.2f×", shot.zoom))
            }
            for shot in plan.manual {
                block(&context, x: shot.start * scale, y: 78, width: (shot.end - shot.start) * scale,
                      color: .indigo, label: String(format: "M %.2f×", shot.zoom))
            }
            for step in steps {
                block(&context, x: step.at * scale, y: 110, width: max(5, step.length * scale),
                      color: step.needsText ? .orange : .teal, label: step.kind.title)
            }
        }
    }

    private func block(_ context: inout GraphicsContext, x: Double, y: Double, width: Double, color: Color, label: String) {
        let bounds = CGRect(x: x, y: y, width: max(3, width - 1.5), height: 28)
        let shape = Path(roundedRect: bounds, cornerRadius: min(bounds.width / 2, 5))
        context.fill(shape, with: .color(Color(nsColor: .windowBackgroundColor)))
        context.fill(shape, with: .color(color.opacity(0.23)))
        context.stroke(shape, with: .color(color.opacity(0.7)), lineWidth: 1)
        let text = context.resolve(Text(label).font(.caption.weight(.medium)).foregroundColor(.primary))
        if text.measure(in: CGSize(width: 180, height: 22)).width + 12 < bounds.width {
            context.draw(text, at: CGPoint(x: x + 6, y: bounds.midY), anchor: .leading)
        }
    }
}
