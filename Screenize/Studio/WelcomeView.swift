import AppKit
import SwiftUI

struct WelcomeView: View {
    @ObservedObject var model: StudioModel
    @State private var recent = [URL]()

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                Text("Screenize").font(.system(size: 32, weight: .bold))
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("Version \(version)").foregroundStyle(.secondary).font(.callout)
                }
                VStack(spacing: 10) {
                    action("New Recording…", icon: "record.circle") { model.configure(.direct) }
                        .buttonStyle(.borderedProminent)
                    action("Rehearse a Scenario…", icon: "list.bullet.rectangle") { model.configure(.rehearsal) }
                    action("Import Movie…", icon: "square.and.arrow.down") { model.importPanel() }
                    action("Open Project…", icon: "folder") { model.openPanel() }
                }
                .controlSize(.large).frame(width: 248).padding(.top, 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text("Recent Projects").font(.headline).padding(20)
                List(recent, id: \.self) { url in
                    Button { model.open(url) } label: {
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(url.deletingPathExtension().lastPathComponent).fontWeight(.medium)
                                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                    .truncationMode(.middle).foregroundStyle(.secondary).font(.caption)
                            }
                            Spacer()
                        }.lineLimit(1).padding(.vertical, 5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                }
                .listStyle(.sidebar).scrollContentBackground(.hidden)
                .overlay {
                    if recent.isEmpty {
                        EmptyState(title: "No Recent Projects", icon: "clock",
                                   message: "Drop a Screenize project or movie here to get started.")
                    }
                }
            }
            .frame(minWidth: 310, idealWidth: 380, maxWidth: 420).background(.bar)
        }
        .onAppear {
            if NSApp.activationPolicy() != .prohibited {
                recent = NSDocumentController.shared.recentDocumentURLs.filter { $0.pathExtension.lowercased() == "screenize" }
            }
        }
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
        }
    }
}

struct EmptyState: View {
    let title: String
    let icon: String
    let message: String

    var body: some View {
        if #available(macOS 14, *) {
            ContentUnavailableView(title, systemImage: icon, description: Text(message))
        } else {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.largeTitle)
                Text(title).font(.headline)
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding()
        }
    }
}
