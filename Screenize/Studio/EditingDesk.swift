import AVKit
import SwiftUI

struct EditingDesk: View {
    @ObservedObject var model: StudioModel

    var body: some View {
        VStack(spacing: 0) {
            if let output = model.exported {
                HStack {
                    Label(output.lastPathComponent, systemImage: "checkmark.circle.fill")
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
                    Button { model.exported = nil } label: {
                        Label("Dismiss", systemImage: "xmark.circle.fill")
                    }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }.padding(10)
                Divider()
            }
            if model.take == nil {
                VStack(spacing: 14) {
                    EmptyState(title: "Add a Take", icon: "film.stack",
                               message: "Record a screen or window, or import a movie to begin editing.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Record…") { model.configure(.direct) }.buttonStyle(.borderedProminent)
                        Button("Import Movie…") { model.importPanel() }
                        Button("Rehearse…") { model.configure(.rehearsal) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                preview
                Divider()
                Transport(model: model, clock: model.playhead)
            }
            if model.take != nil || !model.steps.isEmpty {
                Divider()
                TimelineStrip(model: model)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(model.busy)
    }

    private var preview: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            Color.black
                .aspectRatio(model.outputSize, contentMode: .fit)
                .overlay {
                    PlayerSurface(model: model)
                    if !model.playing, let poster = model.poster {
                        Image(decorative: poster, scale: 1).resizable().scaledToFit()
                    }
                }
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .padding(16)
                .accessibilityLabel("Movie preview")
            if let error = model.previewError {
                VStack {
                    Spacer()
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption)
                        .lineLimit(2).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }.padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Transport: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var clock: Playhead

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text(clock.time.timecode)
                ViewThatFits {
                    Text("/  \(model.duration.timecode)").foregroundStyle(.secondary)
                    Color.clear.frame(width: 0, height: 1)
                }
            }
            .font(.callout.monospacedDigit()).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 18) {
                Button { model.seek(0) } label: { Label("Go to Start", systemImage: "backward.end.fill") }
                Button { model.toggle() } label: {
                    Label(model.playing ? "Pause" : "Play", systemImage: model.playing ? "pause.fill" : "play.fill")
                        .font(.title2).frame(width: 24)
                }
                .keyboardShortcut(.space, modifiers: []).help("Play or pause (Space)")
                .disabled(!model.canPlay)
                Button { model.halt(); model.seek(model.duration) } label: { Label("Go to End", systemImage: "forward.end.fill") }
            }
            .labelStyle(.iconOnly).font(.body)
            HStack(spacing: 16) {
                Button { model.show(.camera) } label: {
                    Text(String(format: "%.2f×", model.plan.sample(at: clock.time).zoom)).monospacedDigit()
                }.help("Show camera settings")
                Button { model.split() } label: { Label("Split Clip", systemImage: "scissors") }
                    .labelStyle(.iconOnly).help("Split clip at playhead (⌘B)")
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.borderless).foregroundStyle(.primary).padding(.horizontal, 16).frame(height: 48)
    }
}

private struct PlayerSurface: NSViewRepresentable {
    let model: StudioModel

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = model.player
        model.surface = view
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== model.player { view.player = model.player }
    }
}
