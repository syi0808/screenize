import Darwin
import Foundation

struct ProjectStore {
    let url: URL
    private var manifest: URL { url.appendingPathComponent("project.json") }
    private var recordings: URL { url.appendingPathComponent("recording", isDirectory: true) }
    private let files = FileManager.default

    init(_ url: URL) {
        self.url = url.standardizedFileURL
    }

    @discardableResult
    func create(name: String, scenario: [Step] = []) throws -> Project {
        try require(url.pathExtension.lowercased() == "screenize", "Use a .screenize package.")
        let project = Project(name: name, scenario: scenario)
        try project.validate()
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        do {
            try files.createDirectory(at: recordings, withIntermediateDirectories: false)
            try write(project)
        } catch {
            try? files.removeItem(at: recordings)
            try? files.removeItem(at: url)
            throw error
        }
        return project
    }

    func load() throws -> Project {
        let data = try Data(contentsOf: checkedFile("project.json"))
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Header.self, from: data).version
        guard version == Project.format else {
            throw StudioError("This is a v\(version) project. Import a copy to keep the original intact.", code: "incompatible_version")
        }
        let project = try decoder.decode(Project.self, from: data)
        try project.validate()
        return project
    }

    func checkedFile(_ relativePath: String) throws -> URL {
        let target = url.appendingPathComponent(relativePath).standardizedFileURL.resolvingSymlinksInPath()
        let root = url.resolvingSymlinksInPath().path + "/"
        try require(target.path.hasPrefix(root) && !relativePath.hasPrefix("/") &&
                    !relativePath.split(separator: "/").contains(".."), "File is outside the project.")
        return target
    }

    private func write(_ project: Project) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(project).write(to: manifest, options: .atomic)
    }

    /// The directory inode survives atomic project.json replacement across GUI and CLI processes.
    private func withLock<T>(_ body: () throws -> T) throws -> T {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY)
        guard descriptor >= 0 else { throw StudioError("Cannot open project directory.", code: "io_error") }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw StudioError.conflict }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    @discardableResult
    func commit(_ change: Change, revision: Int) throws -> Project {
        try withLock {
            var project = try load()
            guard project.revision == revision else { throw StudioError.conflict }
            try project.apply(change)
            project.revision += 1
            try write(project)
            return project
        }
    }

    /// Copy the media before taking the lock. Publish the take only if the whole edit is valid.
    func add(media: URL, duration: Double, events: [Step], mode: CaptureMode, source: String,
             revision: Int, initial: Edit? = nil) throws -> Project {
        let id = UUID()
        let ext = media.pathExtension.lowercased()
        try require(["mp4", "mov", "m4v"].contains(ext), "Expected MOV, MP4 or M4V.")
        let path = "recording/\(id.uuidString).\(ext)"
        let directory = try checkedFile("recording")
        try require(directory == recordings.resolvingSymlinksInPath() &&
                    (try recordings.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true,
                    "Invalid recording directory.")
        let destination = url.appendingPathComponent(path)
        let edit = initial ?? Edit(clips: [Clip(start: 0, end: duration)])
        let take = Take(id: id, mode: mode, source: source, mediaPath: path, duration: duration, events: events, edit: edit)
        let attributes = try media.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        try require(attributes.isRegularFile == true && attributes.isSymbolicLink != true,
                    "Expected a local movie file.")
        try files.copyItem(at: media, to: destination)
        do {
            return try withLock {
                var project = try load()
                guard project.revision == revision else { throw StudioError.conflict }
                project.append(take)
                project.revision += 1
                try project.validate()
                try write(project)
                return project
            }
        } catch {
            try? files.removeItem(at: destination)
            throw error
        }
    }
}
