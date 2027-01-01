//
//  PackageLibrary.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A package the Mac's TeX distribution has.
nonisolated struct InstalledPackage: Identifiable, Hashable, Sendable {
    /// What `\usepackage` takes, such as amsmath.
    let name: String
    /// What the distribution calls the collection it came in.
    let bundle: String
    /// What it's for, in a few words.
    let summary: String
    let details: String
    /// Its manual on this Mac, if the documentation is installed.
    let manual: URL?

    var id: String { name }
}

// External TexLab specialist
/// What a package gives a document, read from the package itself.
nonisolated struct PackageContents: Hashable, Sendable {
    nonisolated struct Item: Identifiable, Hashable, Sendable {
        /// Without the backslash.
        let name: String
        let explanation: String?
        /// Nil when the package doesn't say.
        let arguments: Int?

        var id: String { name }
    }

    var commands: [Item] = []
    var environments: [Item] = []
    var options: [String] = []
    /// Packages it loads.
    var loads: [String] = []
}

// External TexLab specialist
/// The packages installed on this Mac and what's in them, read once from the distribution's
/// own records, never from the internet.
actor PackageLibrary {
    static let shared = PackageLibrary()

    private var installed: [URL: [InstalledPackage]] = [:]
    private var files: [URL: [String: URL]] = [:]
    private var contents: [String: PackageContents] = [:]

    /// The installed packages by name; empty without a TeX Live distribution.
    func packages(in distribution: TeXDistribution) async -> [InstalledPackage] {
        let bin = distribution.binDirectory
        if let known = installed[bin] { return known }
        guard let root = Self.root(of: bin) else { return [] }
        let found = Self.read(root)
        installed[bin] = found.packages
        files[bin] = found.files
        return found.packages
    }

    /// What `name` defines; nil when it isn't installed or can't be read.
    func contents(of name: String, in distribution: TeXDistribution) async -> PackageContents? {
        let bin = distribution.binDirectory
        let key = bin.path(percentEncoded: false) + "\n" + name
        if let known = contents[key] { return known }
        _ = await packages(in: distribution)
        guard let file = files[bin]?[name], let data = try? Data(contentsOf: file) else { return nil }
        let result = Self.scan(String(decoding: data, as: UTF8.self), of: name)
        contents[key] = result
        return result
    }

    // MARK: - The distribution's records

    /// The folder holding tlpkg, above the real bin folder a link such as /Library/TeX/texbin
    /// leads to.
    private static func root(of bin: URL) -> URL? {
        // The programs are links too, when bin is a folder of Homebrew's.
        let program = bin.appending(path: "kpsewhich").resolvingSymlinksInPath().deletingLastPathComponent()
        for start in [bin.resolvingSymlinksInPath(), program] {
            var folder = start
            for _ in 0..<4 {
                folder = folder.deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: folder.appending(path: "tlpkg/texlive.tlpdb").path(percentEncoded: false)) {
                    return folder
                }
            }
        }
        return nil
    }

    private static func read(_ root: URL) -> (packages: [InstalledPackage], files: [String: URL]) {
        guard let data = try? Data(contentsOf: root.appending(path: "tlpkg/texlive.tlpdb"), options: .mappedIfSafe) else { return ([], [:]) }
        var packages: [String: InstalledPackage] = [:]
        var files: [String: URL] = [:]
        var bundle = "", summary = ""
        var details: [String] = [], styles: [String] = []
        var manuals: [(path: String, isMain: Bool)] = []

        func url(_ path: String) -> URL {
            root.appending(path: path.hasPrefix("RELOC/") ? "texmf-dist/" + path.dropFirst(6) : path)
        }
        func finish() {
            for style in styles {
                let name = String(style.dropLast(4).split(separator: "/").last ?? "")
                // The package named like its bundle wins over a copy in another one.
                guard !name.isEmpty, packages[name] == nil || bundle == name else { continue }
                let manual = manuals.first { $0.path.hasSuffix("/\(name).pdf") } ?? manuals.first { $0.path.hasSuffix("/\(name)-doc.pdf") }
                    ?? manuals.first { $0.path.hasSuffix("/\(bundle)manual.pdf") }
                    ?? manuals.first { $0.isMain } ?? manuals.first { $0.path.hasSuffix("/\(bundle).pdf") } ?? (manuals.count == 1 ? manuals.first : nil)
                packages[name] = InstalledPackage(name: name, bundle: bundle, summary: summary, details: details.joined(separator: " "), manual: manual.map { url($0.path) })
                files[name] = url(style)
            }
            (bundle, summary, details, styles, manuals) = ("", "", [], [], [])
        }
        // Lines are picked by their first bytes: the records are 20 MB, mostly other files.
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var start = 0
            while start < bytes.count {
                let end = bytes[start...].firstIndex(of: 0x0A) ?? bytes.count
                defer { start = end + 1 }
                guard end > start else { finish(); continue }
                let first = bytes[start]
                // n(ame), s(hortdesc), l(ongdesc) or a file.
                guard first == 0x6E || first == 0x73 || first == 0x6C || first == 0x20 else { continue }
                if first == 0x20 {
                    let hasDetails = bytes[end - 1] == 0x22
                    let isStyle = end - start > 4 && bytes[end - 1] == 0x79 && bytes[end - 4] == 0x2E
                    let isPDF = bytes[end - 1] == 0x66
                    guard hasDetails || isStyle || isPDF else { continue }
                }
                let line = String(decoding: bytes[start..<end], as: UTF8.self)
                if line.hasPrefix("name ") {
                    bundle = String(line.dropFirst(5))
                } else if line.hasPrefix("shortdesc ") {
                    summary = String(line.dropFirst(10))
                } else if line.hasPrefix("longdesc ") {
                    details.append(String(line.dropFirst(9)))
                } else if first == 0x20 {
                    let path = String(line.dropFirst().prefix { $0 != " " })
                    if path.hasSuffix(".sty"), path.contains("/tex/") {
                        styles.append(path)
                    } else if path.hasSuffix(".pdf"), path.contains("/doc/") {
                        let note = line.lowercased()
                        manuals.append((path, ["documentation", "manual", "user guide", "user's guide"].contains { note.contains($0) }))
                    }
                }
            }
            finish()
        }
        // Only what is really on the disk: the records also list what was left out.
        let present = packages.values.filter { FileManager.default.fileExists(atPath: files[$0.name]?.path(percentEncoded: false) ?? "") }
            .map { package in
                guard let manual = package.manual, !FileManager.default.fileExists(atPath: manual.path(percentEncoded: false)) else { return package }
                return InstalledPackage(name: package.name, bundle: package.bundle, summary: package.summary, details: package.details, manual: nil)
            }
        return (present.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, files)
    }

    // MARK: - What a package defines

    /// Names with letters only: others, with @, _ or :, are for the package's own use.
    private static let commandPattern = try! NSRegularExpression(
        pattern: #"\\(?:newcommand|providecommand|DeclareRobustCommand|newrobustcmd|(?:New|Provide|Declare)(?:Expandable)?DocumentCommand|DeclareMathOperator|DeclareMathSymbol|DeclareSymbolFontAlphabet|DeclareMathAlphabet|DeclareMathAccent|DeclarePairedDelimiter[XP]*)\s*\*?\s*\{?\s*\\([A-Za-z]+)(?![A-Za-z@_:])\s*\}?\s*(?:\[(\d)\])?"#)
    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"^[ \t]*\\(?:long|protected|global|x?def|gdef|let)?\\?(?:x|g|e)?(?:def|let)\\([A-Za-z]+)(?![A-Za-z@_:])((?:#\d)*)"#, options: .anchorsMatchLines)
    private static let environmentPattern = try! NSRegularExpression(
        pattern: #"\\(?:newenvironment|(?:New|Declare)DocumentEnvironment|newtcolorbox|lstnewenvironment)\s*\*?\s*\{([A-Za-z]+\*?)\}\s*(?:\[(\d)\])?"#)
    private static let optionPattern = try! NSRegularExpression(pattern: #"\\Declare(?:Void|Bool|String|Complementary)?Option[X]?\s*\{([A-Za-z0-9 -]+)\}"#)
    private static let commentPattern = try! NSRegularExpression(pattern: #"(?<!\\)%.*$"#, options: .anchorsMatchLines)

    /// LaTeX's and TeX's own commands.
    private static let standard: Set<String> = Set(LaTeXCatalog.allCommands).subtracting(PackageRequirements.commands.keys)
        .union(["begin", "end", "par", "protect", "csname", "endcsname", "else", "fi", "relax", "item", "sum", "int", "prod", "frac", "above", "over", "atop",
                "ExecuteOptions", "ProcessOptions", "baselinestretch", "listof", "makelabel", "descriptionlabel", "eqno", "leqno", "frenchspacing"])

    nonisolated static func scan(_ source: String, of package: String = "") -> PackageContents {
        let end = (source as NSString).range(of: "\n\\endinput", options: .backwards)
        let whole = end.location == NSNotFound ? source : (source as NSString).substring(to: end.location)
        let text = commentPattern.stringByReplacingMatches(in: whole, range: NSRange(location: 0, length: (whole as NSString).length), withTemplate: "")
        let string = text as NSString
        let range = NSRange(location: 0, length: string.length)
        func part(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            match.range(at: index).location == NSNotFound ? nil : string.substring(with: match.range(at: index))
        }

        var commands: [String: Int?] = [:]
        for match in definitionPattern.matches(in: text, range: range) {
            guard let name = part(match, 1) else { continue }
            let count = (part(match, 2)?.count ?? 0) / 2
            commands[name] = .some(count > 0 ? count : nil)
        }
        for match in commandPattern.matches(in: text, range: range) {
            guard let name = part(match, 1) else { continue }
            commands[name] = .some(part(match, 2).flatMap { Int($0) })
        }
        var environments: [String: Int?] = [:]
        for match in environmentPattern.matches(in: text, range: range) {
            guard let name = part(match, 1) else { continue }
            environments[name] = .some(part(match, 2).flatMap { Int($0) })
        }
        // An environment made by hand has an \endname beside its \name.
        for name in commands.keys where name.hasPrefix("end") && name.count > 3 {
            let base = String(name.dropFirst(3))
            guard let count = commands[base] else { continue }
            environments[base] = environments[base] ?? count
            commands[name] = nil
            commands[base] = nil
        }

        // A package also redefines LaTeX's own, which aren't what it's for.
        for name in commands.keys where standard.contains(name) {
            commands[name] = nil
        }
        // What is known to need it, which it may define in files of its own, as TikZ does.
        for (name, packages) in PackageRequirements.commands where packages.first == package && commands[name] == nil {
            commands[name] = .some(nil)
        }
        for (name, packages) in PackageRequirements.environments where packages.first == package && environments[name] == nil {
            environments[name] = .some(nil)
        }

        var result = PackageContents()
        func items(_ names: [String: Int?], _ explanations: [String: String]) -> [PackageContents.Item] {
            names.filter { $0.key.count > 1 }
                .map { PackageContents.Item(name: $0.key, explanation: explanations[$0.key], arguments: $0.value) }
                // Those that can be explained first.
                .sorted { ($0.explanation == nil ? 1 : 0, $0.name.lowercased(), $0.name) < ($1.explanation == nil ? 1 : 0, $1.name.lowercased(), $1.name) }
        }
        result.commands = items(commands, LaTeXCatalog.commandDescriptions.merging(PackageGuide.commands) { $1 })
        result.environments = items(environments, PackageGuide.environments)
        var seen = Set<String>()
        result.options = optionPattern.matches(in: text, range: range).compactMap { part($0, 1)?.trimmingCharacters(in: .whitespaces) }.filter { seen.insert($0).inserted }
        result.loads = PackageRequirements.packagesLoaded(by: text).sorted()
        return result
    }
}
