//
//  SnippetStore.swift
//  TexLab
//

import Foundation
import Observation

// External TexLab specialist
/// The writer's snippets, for all projects and for single ones, and which suggestions were
/// made. Kept in one readable file in Application Support; nothing is ever written to a
/// project.
@Observable
final class SnippetStore {
    static let shared = SnippetStore()
    static let version = 1
    /// How many structures TexLab offers to make snippets of in one day.
    static let suggestionsPerDay = 3

    /// The folder the file is in. Tests use one of their own.
    nonisolated(unsafe) static var folder = URL.applicationSupportDirectory.appending(path: "TexLab", directoryHint: .isDirectory)

    private(set) var everywhere: [PersonalSnippet] = []
    /// By the canonical path of the project's main file.
    private(set) var byProject: [String: [PersonalSnippet]] = [:]
    /// What was offered, and when.
    private(set) var offered: [String: Date] = [:]
    private(set) var declined: Set<String> = []

    private static var file: URL { folder.appending(path: "Snippets.json") }

    private nonisolated struct Contents: Codable {
        var version: Int
        var allProjects: [PersonalSnippet]
        var projects: [String: [PersonalSnippet]]
        var offered: [String: Date]
        var declined: [String]

        private enum CodingKeys: String, CodingKey {
            case version, allProjects, projects, offered, declined
        }

        init(version: Int, allProjects: [PersonalSnippet], projects: [String: [PersonalSnippet]], offered: [String: Date], declined: [String]) {
            self.version = version
            self.allProjects = allProjects
            self.projects = projects
            self.offered = offered
            self.declined = declined
        }

        /// Takes what can be read: one damaged snippet doesn't cost the others.
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? values.decode(Int.self, forKey: .version)) ?? 0
            allProjects = (try? values.decode([Readable].self, forKey: .allProjects))?.compactMap(\.snippet) ?? []
            projects = ((try? values.decode([String: [Readable]].self, forKey: .projects)) ?? [:]).mapValues { $0.compactMap(\.snippet) }
            offered = (try? values.decode([String: Date].self, forKey: .offered)) ?? [:]
            declined = (try? values.decode([String].self, forKey: .declined)) ?? []
        }

        private struct Readable: Decodable {
            var snippet: PersonalSnippet?
            init(from decoder: any Decoder) throws { snippet = try? PersonalSnippet(from: decoder) }
        }
    }

    init() {
        load()
    }

    func load() {
        everywhere = []
        byProject = [:]
        offered = [:]
        declined = []
        guard let data = try? Data(contentsOf: Self.file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let contents = try? decoder.decode(Contents.self, from: data) else {
            return setAside()
        }
        everywhere = contents.allProjects
        byProject = contents.projects
        offered = contents.offered
        declined = Set(contents.declined)
        // Something wasn't understood — damage, or a newer TexLab's file — so the original
        // is kept before this version writes its own.
        let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let written = ((raw?["allProjects"] as? [Any])?.count ?? 0) + ((raw?["projects"] as? [String: Any])?.values.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) } ?? 0)
        if contents.version > Self.version || written != everywhere.count + byProject.values.reduce(0, { $0 + $1.count }) {
            setAside()
        }
    }

    /// Keeps a copy of a file that can't be read, rather than writing over it.
    private func setAside() {
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        try? FileManager.default.copyItem(at: Self.file, to: Self.folder.appending(path: "Snippets (unreadable \(stamp)).json"))
    }

    private func save() {
        let contents = Contents(version: Self.version, allProjects: everywhere, projects: byProject.filter { !$0.value.isEmpty }, offered: offered, declined: declined.sorted())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try encoder.encode(contents).write(to: Self.file, options: .atomic)
        } catch {
            NSLog("TexLab couldn't save the snippets: %@", error.localizedDescription)
        }
    }

    // MARK: - Snippets

    /// A project's own snippets, then those for all projects.
    func snippets(for project: String?) -> [PersonalSnippet] {
        (project.flatMap { byProject[$0] } ?? []) + everywhere
    }

    func isEverywhere(_ id: PersonalSnippet.ID) -> Bool {
        everywhere.contains { $0.id == id }
    }

    /// Adds a snippet, or changes the one with its identity, where it is or elsewhere.
    /// Nil is for all projects.
    func put(_ snippet: PersonalSnippet, in project: String?, at index: Int? = nil) {
        var snippet = snippet
        snippet.count = nil
        let place = everywhere.firstIndex { $0.id == snippet.id } ?? project.flatMap { byProject[$0]?.firstIndex { $0.id == snippet.id } }
        let wasEverywhere = isEverywhere(snippet.id)
        remove(snippet.id, saves: false)
        let isSameList = wasEverywhere == (project == nil)
        if let project {
            var list = byProject[project] ?? []
            list.insert(snippet, at: min(index ?? (isSameList ? place : nil) ?? list.count, list.count))
            byProject[project] = list
        } else {
            everywhere.insert(snippet, at: min(index ?? (isSameList ? place : nil) ?? everywhere.count, everywhere.count))
        }
        save()
    }

    /// Removes a snippet, and says where it was, to put it back.
    @discardableResult
    func remove(_ id: PersonalSnippet.ID, saves: Bool = true) -> (project: String?, index: Int)? {
        var place: (String?, Int)?
        if let index = everywhere.firstIndex(where: { $0.id == id }) {
            everywhere.remove(at: index)
            place = (nil, index)
        }
        for (project, list) in byProject {
            guard let index = list.firstIndex(where: { $0.id == id }) else { continue }
            byProject[project]?.remove(at: index)
            place = (project, index)
        }
        if saves, place != nil { save() }
        return place
    }

    // MARK: - Suggestions

    /// Whether `structure` may be offered now: once each, and only a few a day.
    func mayOffer(_ structure: String, now: Date = .now) -> Bool {
        offered[structure] == nil && !declined.contains(structure)
            && offered.values.count { Calendar.current.isDate($0, inSameDayAs: now) } < Self.suggestionsPerDay
    }

    func noteOffered(_ structure: String, now: Date = .now) {
        offered[structure] = now
        save()
    }

    func decline(_ structure: String) {
        declined.insert(structure)
        save()
    }
}
