//
//  FinalCheckModel.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

// External TexLab specialist
/// Something to look at before a document is handed in.
nonisolated struct FinalCheckFinding: Identifiable, Hashable, Sendable {
    /// How much it stands in the way, most first.
    nonisolated enum Severity: Int, CaseIterable, Comparable, Sendable {
        case mustFix, worthALook, note

        static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }

        var title: String {
            switch self {
            case .mustFix: String(localized: "Must Fix")
            case .worthALook: String(localized: "Worth a Look")
            case .note: String(localized: "Notes")
            }
        }
    }

    nonisolated enum Topic: Int, Comparable, Sendable {
        case typesetting, references, leftovers, layout, writing

        static func < (lhs: Topic, rhs: Topic) -> Bool { lhs.rawValue < rhs.rawValue }

        var title: String {
            switch self {
            case .typesetting: String(localized: "Typesetting")
            case .references: String(localized: "References and files")
            case .leftovers: String(localized: "Leftovers")
            case .layout: String(localized: "Layout")
            case .writing: String(localized: "Writing")
            }
        }

        var systemImage: String {
            switch self {
            case .typesetting: "hammer"
            case .references: "link"
            case .leftovers: "pencil.and.list.clipboard"
            case .layout: "rectangle.portrait.and.arrow.right"
            case .writing: "text.magnifyingglass"
            }
        }
    }

    /// A place in the source. The line's own text finds it again after edits above it.
    nonisolated struct Location: Hashable, Sendable {
        /// Nil for a document that hasn't been saved.
        var file: URL?
        /// 1-based.
        var line: Int
        /// The line as it was checked, without the spaces around it.
        var lineText = ""
        /// The word or command to show in the line.
        var match: String?
        /// What is here, when a finding has several places that differ.
        var name: String?
    }

    /// What it is about, not where: the same after the lines move, so that a finding stays
    /// ignored.
    var id: String
    var severity: Severity
    var topic: Topic
    /// One plain sentence.
    var message: String
    /// What to do about it, or more about it.
    var detail: String?
    var locations: [Location] = []
    /// The misspelled word, which can be learned.
    var word: String?

    /// Errors TeX stops at are not a matter of taste.
    var canBeIgnored: Bool { topic != .typesetting || severity != .mustFix }
}

/// What the check found out about the typeset document.
nonisolated struct FinalCheckFacts: Hashable, Sendable {
    var pages: Int?
    var words = 0
    var fileSize: Int?
    var pdfDate: Date?
}

/// What a finished check says.
nonisolated struct FinalCheckReport: Sendable {
    /// Whether the findings are about a PDF made just now.
    nonisolated enum Typeset: Hashable, Sendable {
        case fresh
        /// TeX ran and stopped before it made a PDF.
        case noPDF
        /// TeX couldn't run, and why.
        case notRun(String)
    }

    var findings: [FinalCheckFinding] = []
    var facts = FinalCheckFacts()
    var typeset: Typeset = .fresh
    /// The PDF the check made.
    var pdf: Data?
    /// The name the PDF is exported under.
    var name = ""
    /// The text of each file checked, by canonical path; an untitled document's is "".
    var texts: [String: String] = [:]
    /// The pictures used and when they were last changed.
    var pictures: [URL: Date] = [:]
    var date = Date()
}

/// The answer at the top of the check.
nonisolated struct FinalCheckVerdict: Hashable, Sendable {
    nonisolated enum Level: Sendable { case ready, almost, notReady }

    var level: Level
    var title: String
    var detail: String

    init(findings: [FinalCheckFinding], typeset: FinalCheckReport.Typeset) {
        let must = findings.filter { $0.severity == .mustFix }.count
        let look = findings.filter { $0.severity == .worthALook }.count
        let lookText = look == 1 ? String(localized: "One more thing is worth a look.") : String(localized: "\(look) more things are worth a look.")
        if must > 0 {
            level = .notReady
            title = must == 1 ? String(localized: "Not ready: 1 thing to fix") : String(localized: "Not ready: \(must) things to fix")
            if case .notRun(let reason) = typeset {
                detail = String(localized: "The document couldn’t be typeset, so this is only part of the check. \(reason)")
            } else if typeset == .noPDF {
                detail = String(localized: "TeX stopped without making a PDF, so its pages couldn’t be checked.")
            } else {
                detail = look == 0 ? String(localized: "The list says what stands in the way.") : lookText
            }
        } else if case .notRun(let reason) = typeset {
            level = .notReady
            title = String(localized: "Only partly checked")
            detail = String(localized: "The text is checked, but the document couldn’t be typeset. \(reason)")
        } else if typeset == .noPDF {
            level = .notReady
            title = String(localized: "Not ready: there is no PDF")
            detail = String(localized: "TeX made no pages, so there is nothing to hand in yet.")
        } else if look > 0 {
            level = .almost
            title = look == 1 ? String(localized: "Almost ready: 1 thing is worth a look") : String(localized: "Almost ready: \(look) things are worth a look")
            detail = String(localized: "Nothing is broken. Decide on these, then hand it in.")
        } else {
            level = .ready
            title = String(localized: "Ready to submit")
            detail = String(localized: "The document typesets cleanly and nothing was left behind.")
        }
    }
}

/// The stages of a check, for its progress.
nonisolated enum FinalCheckStage: Int, CaseIterable, Sendable {
    case reading, typesetting, pages, spelling

    var title: String {
        switch self {
        case .reading: String(localized: "Reading the whole document…")
        case .typesetting: String(localized: "Typesetting a fresh copy…")
        case .pages: String(localized: "Looking at the pages…")
        case .spelling: String(localized: "Checking the words…")
        }
    }
}
