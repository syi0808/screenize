import AppKit
import SwiftUI

/// AppKit owns pane resizing, restored divider positions and the sidebar material.
struct Workspace: NSViewControllerRepresentable {
    let model: StudioModel

    func makeNSViewController(context: Context) -> WorkspaceController {
        WorkspaceController(model: model)
    }

    func updateNSViewController(_ controller: WorkspaceController, context: Context) {
        controller.view.window?.representedURL = model.projectURL
    }
}

@MainActor
final class WorkspaceController: NSSplitViewController {
    private let sidebar: NSSplitViewItem
    private let inspector: NSSplitViewItem

    init(model: StudioModel) {
        let left = NSHostingController(rootView: TakeSidebar(model: model))
        let center = NSHostingController(rootView: EditingDesk(model: model))
        let right = NSHostingController(rootView: InspectorPanel(model: model))
        left.sizingOptions = []
        center.sizingOptions = []
        right.sizingOptions = []
        sidebar = NSSplitViewItem(sidebarWithViewController: left)
        inspector = NSSplitViewItem(inspectorWithViewController: right)
        super.init(nibName: nil, bundle: nil)
        model.workspace = self
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        let editor = NSSplitViewItem(viewController: center)
        editor.minimumThickness = 390
        configure(sidebar, min: 185, max: 320, fraction: 0.17)
        configure(inspector, min: 292, max: 430, fraction: 0.255)
        minimumThicknessForInlineSidebars = 920
        addSplitViewItem(sidebar)
        addSplitViewItem(editor)
        addSplitViewItem(inspector)
        splitView.autosaveName = "Screenize.StudioPanes"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func configure(_ item: NSSplitViewItem, min: CGFloat, max: CGFloat, fraction: CGFloat) {
        item.canCollapse = true
        item.minimumThickness = min
        item.maximumThickness = max
        item.preferredThicknessFraction = fraction
        item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
    }

    func setInspectorHidden(_ hidden: Bool? = nil) {
        let collapsed = hidden ?? !inspector.isCollapsed
        guard inspector.isCollapsed != collapsed else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            inspector.isCollapsed = collapsed
        } else {
            inspector.animator().isCollapsed = collapsed
        }
    }
}

struct TakeSidebar: View {
    @ObservedObject var model: StudioModel

    private var selection: Binding<UUID?> {
        Binding(get: { model.project?.activeID }, set: { id in
            if let id, id != model.project?.activeID { model.apply(Change(takeID: id)) }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: selection) {
                Section("Takes") {
                    ForEach(Array((model.project?.takes ?? []).enumerated()), id: \.element.id) { index, take in
                        TakeRow(index: index, take: take, url: model.mediaURL(take))
                            .tag(take.id)
                            .contextMenu {
                                Button("Use Actions in Script") {
                                    model.apply(Change(scenario: take.events))
                                    model.show(.script)
                                }.disabled(take.events.isEmpty)
                                Divider()
                                Button("Show Recording in Finder") { model.reveal(take) }
                            }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if model.take == nil { Text("No takes yet").foregroundStyle(.secondary) }
            }
            Divider()
            HStack(spacing: 12) {
                Menu {
                    Button("Record…") { model.configure(.direct) }
                    Button("Rehearse…") { model.configure(.rehearsal) }
                    Button("Import Movie…") { model.importPanel() }
                } label: { Label("Add Take", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Button { model.revealProject() } label: { Label("Show in Finder", systemImage: "folder") }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Show project in Finder")
            }
            .padding(.horizontal, 15).frame(height: 42)
        }
        .disabled(model.busy)
    }
}

private struct TakeRow: View {
    let index: Int
    let take: Take
    let url: URL?

    var body: some View {
        HStack(spacing: 9) {
            SourceStill(url: url, time: take.edit.clips.first?.start ?? 0, size: 160)
                .frame(width: 54, height: 36).clipShape(RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 3) {
                Text("Take \(index + 1)").fontWeight(.medium)
                Text("\(take.mode.rawValue.capitalized) · \(take.edit.duration.shortTime)")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).padding(.vertical, 5)
        .help(take.source)
    }
}
