//
//  SetupCommandsView.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import SwiftUI

/// The document's own commands: what each stands for and where it's used.
struct SetupCommandsView: View {
    var session: DocumentSession
    var model: DocumentSetupModel

    private enum Sheet: Identifiable {
        case add, edit(SetupCommand), rename(SetupCommand)
        var id: String {
            switch self {
            case .add: "add"
            case .edit(let command): "edit \(command.id)"
            case .rename(let command): "rename \(command.id)"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var deleting: SetupCommand?

    var body: some View {
        Form {
            Section {
                if model.commands.isEmpty {
                    Text("None yet. A command of your own saves typing: make \\RR show ℝ, and change it everywhere at once later.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.commands) { row($0) }
            } header: {
                HStack {
                    Text("Your Commands")
                    Spacer()
                    Button("Add Command…", systemImage: "plus") { sheet = .add }
                }
            } footer: {
                if !model.page.otherFiles.isEmpty {
                    Text("\(model.page.otherFiles.formatted(.list(type: .and))) may define more.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: CommandSheet(session: session, model: model, command: nil)
            case .edit(let command): CommandSheet(session: session, model: model, command: command)
            case .rename(let command): RenameCommandSheet(session: session, model: model, command: command)
            }
        }
        .confirmationDialog("Delete \(deleting.map(Self.title) ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { command in
            Button("Delete", role: .destructive) {
                model.change(session, String(localized: "Delete \(Self.title(command))")) { $0.removeStatement(command.statement); return true }
            }
        } message: { command in
            let uses = model.uses(of: command)
            Text(uses.isEmpty ? "It isn’t used anywhere." : "It’s used \(uses.count) times, in \(Set(uses.map(\.file.name)).sorted().formatted(.list(type: .and))). Those places will stop working.")
        }
    }

    private static func title(_ command: SetupCommand) -> String {
        command.kind == .environment ? command.name : "\\" + command.name
    }

    private func row(_ command: SetupCommand) -> some View {
        let uses = model.uses(of: command)
        let shown = command.body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: Self.title(command) + String(repeating: "{…}", count: command.kind == .environment ? 0 : command.blanks))
                    .font(.body.monospaced())
                    .lineLimit(1).truncationMode(.middle)
                Text(verbatim: command.kind == .environment ? String(localized: "An environment of your own, starting with \(shown)") : command.kind == .change ? String(localized: "Changes this command to \(shown)") : String(localized: "Shows \(shown)"))
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.tail)
                    .help(command.body)
                Text(verbatim: status(command, uses)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if command.isEditable { Button("Edit…") { sheet = .edit(command) } }
            Menu {
                if command.isEditable, command.kind != .change { Button("Rename Everywhere…") { sheet = .rename(command) } }
                Button("Show in Source") { session.showSetupSource(command.range) }
                if !command.isConditional {
                    Divider()
                    Button("Delete…", role: .destructive) { deleting = command }
                }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("More for \(command.name)") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func status(_ command: SetupCommand, _ uses: [(file: SetupFile, location: Int)]) -> String {
        if command.isConditional { return String(localized: "Only in some cases (\\if … \\fi)") }
        if command.kind == .change || model.files.isEmpty { return "" }
        let files = Set(uses.map(\.file.name)).sorted()
        switch uses.count {
        case 0: return String(localized: "Not used yet")
        case 1: return String(localized: "Used once, in \(files[0])")
        default: return String(localized: "Used \(uses.count) times, in \(files.formatted(.list(type: .and)))")
        }
    }
}

/// Makes or edits a command, in plain words: when I type this, show that.
private struct CommandSheet: View {
    var session: DocumentSession
    var model: DocumentSetupModel
    var command: SetupCommand?
    @Environment(\.dismiss) private var dismiss

    private enum Kind: Hashable { case words, maths, function }
    @State private var name = ""
    @State private var bodyText = ""
    @State private var blanks = 0
    @State private var kind = Kind.words
    @FocusState private var focus: Bool

    private static let builtIn: Set<String> = ["box", "hbox", "vbox", "day", "month", "year", "time", "number", "count", "def", "the", "put", "circle", "line", "frame", "rule", "skip", "space", "empty", "loop", "repeat", "body", "root", "of", "over", "atop", "choose", "brace", "brack", "copy", "kern", "mark", "message", "output", "read", "special", "unit", "if", "or", "fi", "else", "let", "advance", "cases", "matrix", "top", "bot", "models", "owns", "gets", "not", "strut", "smash", "null", "obeylines", "pagename", "thepage", "index", "glossary", "address", "signature", "opening", "closing", "a", "b", "c", "d", "i", "j", "k", "l", "o", "r", "t", "u", "v", "H", "L", "O", "P", "S", "AA", "AE", "OE", "ae", "aa", "oe", "ss", "TH", "th", "DH", "dh", "DJ", "dj", "NG", "ng"]

    private var cleanName: String { String(name.trimmingCharacters(in: .whitespaces).drop { $0 == "\\" }) }

    private var problem: String? {
        if command == nil, !cleanName.isEmpty {
            if !TeXInput.isCommandName(cleanName) { return String(localized: "A command’s name has only letters, without accents, spaces or digits.") }
            if model.commands.contains(where: { $0.name == cleanName }) { return String(localized: "This document already has \\\(cleanName).") }
            if Self.builtIn.contains(cleanName) || cleanName.hasPrefix("end") || LaTeXCatalog.allCommands.contains(cleanName) || PackageRequirements.commands[cleanName] != nil || session.project?.commands.contains(where: { $0.name == cleanName }) == true {
                return String(localized: "LaTeX already has \\\(cleanName). Choose another name.")
            }
            for package in model.preamble.packageNames where model.contents[package]?.commands.contains(where: { $0.name == cleanName }) == true {
                return String(localized: "The package \(package) already has \\\(cleanName). Choose another name.")
            }
        }
        if !TeXInput.isBalanced(bodyText) { return String(localized: "Every { needs its }, and % would hide the rest of the line.") }
        let used = bodyText.replacingOccurrences(of: "\\#", with: "").matches(of: #/#(\d?)/#).map { Int($0.1) ?? 99 }
        if let highest = used.max(), highest > (kind == .function ? 0 : blanks) { return highest == 99 ? String(localized: "Write \\# to show a # sign.") : String(localized: "#\(highest) needs \(highest) blanks.") }
        return nil
    }

    private var body1: String { bodyText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var written: String {
        // For maths, it works in a formula and in a line of text.
        command == nil && kind == .maths ? "\\ensuremath{\(body1)}" : body1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(command == nil ? "New Command" : "Edit \\\(command!.name)").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 12) {
                GridRow {
                    Text("When I type").gridColumnAlignment(.trailing)
                    HStack(spacing: 2) {
                        Text(verbatim: "\\").font(.body.monospaced())
                        if let command {
                            Text(verbatim: command.name).font(.body.monospaced())
                        } else {
                            TextField("Name", text: $name, prompt: Text(verbatim: "RR")).font(.body.monospaced()).focused($focus)
                        }
                        Text(verbatim: String(repeating: "{…}", count: kind == .function ? 0 : blanks)).font(.body.monospaced()).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("show")
                    TextField("What it shows", text: $bodyText, prompt: Text(verbatim: kind == .function ? "lcm" : kind == .maths ? "\\mathbb{R}" : "King’s College School"), axis: .vertical)
                        .font(.body.monospaced()).lineLimit(1...6)
                }
                if command == nil {
                    GridRow {
                        Text("It’s")
                        Picker("Kind", selection: $kind) {
                            Text("words").tag(Kind.words)
                            Text("maths, like ℝ").tag(Kind.maths)
                            Text("a function’s name, like sin").tag(Kind.function)
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                if kind != .function, command?.kind != .operatorName, command?.usualFirst == nil {
                    GridRow {
                        Text("Blanks")
                        HStack(spacing: 8) {
                            Stepper(value: $blanks, in: 0...9) { Text(verbatim: "\(blanks)").monospacedDigit() }
                            ForEach(1..<(blanks + 1), id: \.self) { number in
                                Button("#\(number)") { bodyText += "#\(number)" }.controlSize(.small).help("Put blank \(number) in what it shows")
                            }
                        }
                    }
                }
            }
            Text("A blank is something you fill in each time you use the command. #1 marks where the first one goes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let command, blanks != command.blanks, !model.uses(of: command).isEmpty {
                Label("It’s already used \(model.uses(of: command).count) times. Each of those places needs its blanks changed too.", systemImage: "info.circle").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(command == nil ? "Add" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || body1.isEmpty || (command == nil && cleanName.isEmpty))
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 440)
        .onAppear {
            if let command {
                bodyText = command.body
                blanks = command.blanks
                if command.kind == .operatorName { kind = .function }
            }
            focus = true
        }
    }

    private func save() {
        dismiss()
        if let command {
            model.change(session, String(localized: "Edit \\\(command.name)")) { $0.changeCommand(command, blanks: blanks, body: body1) }
        } else {
            model.change(session, String(localized: "Add \\\(cleanName)")) { $0.addCommand(cleanName, blanks: kind == .function ? 0 : blanks, body: written, isOperator: kind == .function); return true }
        }
    }
}

private struct RenameCommandSheet: View {
    var session: DocumentSession
    var model: DocumentSetupModel
    var command: SetupCommand
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focus: Bool

    private var isFree: Bool {
        TeXInput.isCommandName(name) && !LaTeXCatalog.allCommands.contains(name) && PackageRequirements.commands[name] == nil && !name.hasPrefix("end")
            && !model.commands.contains { $0.name == name } && !model.files.contains { $0.names.commands[name] != nil }
            && !model.contents.values.contains { $0.commands.contains { $0.name == name } }
    }

    var body: some View {
        let uses = model.uses(of: command)
        let files = Set(uses.map(\.file.name)).count
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename \\\(command.name)").font(.headline)
            TextField("New name", text: $name).font(.body.monospaced()).textFieldStyle(.roundedBorder).focused($focus)
            Text(uses.isEmpty ? "Only its definition changes: it isn’t used yet." : "Its definition and \(uses.count) uses change, in ^[\(files) file](inflect: true). One Undo takes it all back.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !name.isEmpty, name != command.name, !isFree {
                Label("That name is taken, or has something other than letters.", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") {
                    dismiss()
                    session.renameSetupCommand(command.name, to: name)
                }
                .keyboardShortcut(.defaultAction).disabled(!isFree)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { name = command.name; focus = true }
    }
}
