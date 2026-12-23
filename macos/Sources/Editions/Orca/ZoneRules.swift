#if os(macOS)
import Foundation

/// The owner's rules for a zone's agents, by profile, from the zone's
/// settings and the Captain's Save rule: a file of "- " lines each, in
/// `captain/<zone>/`. The Captain's stay in `memory.md`, where Save rule
/// has always put them. A zone inside another follows the outer one's too.
@MainActor
final class ZoneRules: ObservableObject {
    static let shared = {
        let rules = ZoneRules(root: OrcaData.folder.appendingPathComponent("captain", isDirectory: true))
        rules.changed = { CanvasController.shared?.writeZoneFiles() }
        return rules
    }()
    static let longest = 1000

    enum Profile: String, CaseIterable, Identifiable {
        case everyone = "Everyone", captain = "Captain", installer = "Installer", monitor = "Monitor", feature = "Feature"

        static let jobs = allCases.filter { $0 != .everyone }

        var id: String { rawValue }
        fileprivate var file: String { self == .captain ? "memory.md" : rawValue.lowercased() + ".md" }

        /// The profile a terminal's job is: any other word, or none, is a Feature, as its row shows it.
        static func of(_ job: String?) -> Profile {
            jobs.first { $0.rawValue == job } ?? .feature
        }
    }

    /// One rule a profile follows, and where it's set.
    struct Source: Equatable {
        let text: String
        let zone: UUID
        let profile: Profile
    }

    private let root: URL
    @Published private(set) var revision = 0
    /// Run after a change, to bring the zone files the agents read up to date.
    var changed: () -> Void = {}

    init(root: URL) { self.root = root }

    func url(_ profile: Profile, in zone: UUID) -> URL {
        root.appendingPathComponent(zone.uuidString, isDirectory: true).appendingPathComponent(profile.file)
    }

    func rules(_ profile: Profile, in zone: UUID) -> [String] {
        ((try? String(contentsOf: url(profile, in: zone), encoding: .utf8)) ?? "")
            .components(separatedBy: .newlines)
            .map { ($0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Replaces a profile's rules. Throws when they can't be saved, or when
    /// the ones there can't be read, which this would overwrite.
    func set(_ rules: [String], _ profile: Profile, in zone: UUID) throws {
        let url = url(profile, in: zone)
        if FileManager.default.fileExists(atPath: url.path) { _ = try String(contentsOf: url, encoding: .utf8) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rules.map { "- \($0)\n" }.joined().write(to: url, atomically: true, encoding: .utf8)
        didChange()
    }

    func didChange() {
        revision &+= 1
        changed()
    }

    /// A rule as it's kept: one line, no longer than `longest`.
    static func tidy(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(longest))
    }

    /// What `profile` follows beyond its own rules in `zone`: this zone's for
    /// everyone, then the outer zone's for the profile and for everyone.
    func alsoFollows(_ profile: Profile, in zone: UUID, parent: UUID?) -> [Source] {
        var places: [(UUID, Profile)] = profile == .everyone ? [] : [(zone, .everyone)]
        if let parent { places += (profile == .everyone ? [] : [(parent, profile)]) + [(parent, .everyone)] }
        return places.flatMap { zone, profile in
            rules(profile, in: zone).map { Source(text: $0, zone: zone, profile: profile) }
        }
    }

    /// All a profile's agents in `zone` follow, as lines, the closest first; nil with none.
    func text(for profile: Profile, in zone: UUID, parent: UUID?) -> String? {
        let all = rules(profile, in: zone) + alsoFollows(profile, in: zone, parent: parent).map(\.text)
        return all.isEmpty ? nil : all.map { "- " + $0 }.joined(separator: "\n")
    }

    /// `text` for each profile with rules, as the hooks read it from a pane's zone file.
    func texts(in zone: UUID, parent: UUID?) -> [String: String] {
        Profile.jobs.reduce(into: [:]) { $0[$1.rawValue] = text(for: $1, in: zone, parent: parent) }
    }
}
#endif
