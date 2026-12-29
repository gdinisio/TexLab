//
//  SidebarView.swift
//  TexLab
//

import AppKit
import Foundation
import SwiftUI

/// The sidebar: five navigators, like Xcode's — the project's files, the outline, Find,
/// references and issues — chosen with the icons along the top or ⌘1 to ⌘5.
struct SidebarView: View {
    @Bindable var session: DocumentSession

    var body: some View {
        Group {
            switch session.sidebarTab {
            case .project:
                ProjectSidebar(session: session)
            case .outline:
                OutlineSidebar(session: session)
            case .find:
                FindSidebar(session: session)
            case .references:
                ReferencesSidebar(session: session)
            case .issues:
                IssuesSidebar(session: session)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            NavigatorBar(session: session)
        }
    }
}

/// The row of navigator icons above the sidebar, like Xcode's, floating on Liquid Glass:
/// the chosen one is highlighted, and the Issues icon shows how many there are.
private struct NavigatorBar: View {
    var session: DocumentSession
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SidebarTab.allCases) { tab in
                NavigatorButton(
                    tab: tab,
                    isSelected: session.sidebarTab == tab,
                    badge: tab == .issues ? issuesCount : 0,
                    hasErrors: session.errorCount > 0,
                    highlight: highlight
                ) {
                    withAnimation(.snappy(duration: 0.25)) {
                        session.sidebarTab = tab
                    }
                }
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, NavigatorMetrics.barInset)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var issuesCount: Int {
        session.errorCount + session.warningCount
    }
}

private struct NavigatorButton: View {
    var tab: SidebarTab
    var isSelected: Bool
    var badge: Int
    var hasErrors: Bool
    /// Where the highlight of the chosen navigator slides between buttons.
    var highlight: Namespace.ID
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity, minHeight: NavigatorMetrics.barHeight)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.accentColor.opacity(0.16))
                            .matchedGeometryEffect(id: "selection", in: highlight)
                    } else if isHovered {
                        Capsule()
                            .fill(.quaternary)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(verbatim: badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 14, minHeight: 14)
                            .background(hasErrors ? Color.red : Color.orange, in: Capsule())
                            .offset(x: -1, y: -2)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tab.helpText)
        .accessibilityLabel(badge > 0 ? "\(tab.title), \(badge)" : tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension SidebarTab {
    var title: String {
        switch self {
        case .project: String(localized: "Project")
        case .outline: String(localized: "Outline")
        case .find: String(localized: "Find")
        case .references: String(localized: "References")
        case .issues: String(localized: "Issues")
        }
    }

    var systemImage: String {
        switch self {
        case .project: "folder"
        case .outline: "list.bullet.indent"
        case .find: "magnifyingglass"
        case .references: "books.vertical"
        case .issues: "exclamationmark.triangle"
        }
    }

    var selectedSystemImage: String {
        switch self {
        case .project: "folder.fill"
        case .outline: "list.bullet.indent"
        case .find: "magnifyingglass"
        case .references: "books.vertical.fill"
        case .issues: "exclamationmark.triangle.fill"
        }
    }

    /// The tooltip, with the shortcut.
    var helpText: String {
        let index = (SidebarTab.allCases.firstIndex(of: self) ?? 0) + 1
        switch self {
        case .project: return String(localized: "Project: the files of the project (⌘\(index))")
        case .outline: return String(localized: "Outline: headings, frames and floats (⌘\(index))")
        case .find: return String(localized: "Find in Project (⌘\(index))")
        case .references: return String(localized: "References: labels and bibliography (⌘\(index))")
        case .issues: return String(localized: "Issues: found while typing and by TeX (⌘\(index))")
        }
    }
}

/// The document's structure: the file on screen, or the whole document across the files
/// its main file includes. Selecting an item jumps to it in the editor and preview — in
/// another file if that's where it is — and the selection follows the insertion point.
struct OutlineSidebar: View {
    var session: DocumentSession

    @AppStorage("outlineShowsWholeDocument") private var showsWholeDocument = true
    @State private var selection: OutlineItem.ID?
    @State private var documentSelection: DocumentOutlineNode.ID?

    /// Whether the project has more than one file to show an outline across.
    private var hasDocument: Bool {
        (session.project?.parts.filter { $0.kind != .bibliography }.count ?? 0) > 1
    }

    var body: some View {
        Group {
            if hasDocument && showsWholeDocument {
                documentOutline
            } else {
                fileOutline
            }
        }
        .fillsNavigator()
        .navigatorControls {
            if hasDocument {
                Picker("Outline", selection: $showsWholeDocument) {
                    Text("This File").tag(false)
                    Text("Document").tag(true)
                }
                .navigatorScope()
                .help("Show the headings of this file, or of the whole document")
            }
        }
    }

    // MARK: - This file

    @ViewBuilder
    private var fileOutline: some View {
        if session.outline.isEmpty {
            NavigatorMessage("No Outline", message: "Sections, frames, figures and tables appear here as you write them.")
        } else {
            List(session.outline, children: \.children, selection: $selection) { item in
                OutlineRow(kind: item.kind, title: item.title, line: item.line, fileName: nil)
            }
            .listStyle(.sidebar)
            .onAppear {
                follow(session.currentOutlineItemID)
            }
            .onChange(of: session.currentOutlineItemID) { _, newValue in
                follow(newValue)
            }
            .onChange(of: selection) { _, newValue in
                // Following the insertion point selects its item; only picking a different
                // item moves the editor.
                guard let newValue, newValue != session.currentOutlineItemID,
                      let item = session.outlineItem(withID: newValue) else { return }
                session.revealOutlineItem(item)
            }
        }
    }

    /// Selects the item containing the insertion point without jumping to it.
    private func follow(_ id: OutlineItem.ID?) {
        guard selection != id else { return }
        selection = id
    }

    // MARK: - Whole document

    @ViewBuilder
    private var documentOutline: some View {
        let entries = session.project?.outline ?? []
        if entries.isEmpty {
            NavigatorMessage("No Outline", message: "The chapters and sections of every file of the document appear here.")
        } else {
            List(DocumentStructure.tree(from: entries), children: \.children, selection: $documentSelection) { node in
                OutlineRow(kind: node.entry.kind, title: node.entry.title, line: node.entry.line, fileName: isShown(node.entry.file) ? nil : ProjectFileKind.displayName(of: node.entry.file))
            }
            .listStyle(.sidebar)
            .onAppear {
                followInDocument(entries)
            }
            .onChange(of: session.caretLine) {
                followInDocument(entries)
            }
            .onChange(of: session.currentDocument?.id) {
                followInDocument(entries)
            }
            .onChange(of: documentSelection) { _, newValue in
                guard let newValue, newValue != currentDocumentEntryID(entries),
                      let entry = entries.first(where: { nodeID(of: $0) == newValue }) else { return }
                session.revealOutlineEntry(entry)
            }
        }
    }

    private func isShown(_ file: URL) -> Bool {
        session.fileURL.map { Self.isSameFile($0, file) } ?? false
    }

    /// A quick comparison for the many entries of an outline; symbolic links are rare
    /// inside a project.
    private static func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.path(percentEncoded: false) == rhs.standardizedFileURL.path(percentEncoded: false)
    }

    private func nodeID(of entry: DocumentOutlineEntry) -> DocumentOutlineNode.ID {
        DocumentOutlineNode(entry: entry, children: nil).id
    }

    /// The entry containing the insertion point: the last one before it in the shown file.
    private func currentDocumentEntryID(_ entries: [DocumentOutlineEntry]) -> DocumentOutlineNode.ID? {
        guard let fileURL = session.fileURL else { return nil }
        let line = session.caretLine
        return entries.last { $0.line <= line && Self.isSameFile($0.file, fileURL) }.map(nodeID(of:))
    }

    private func followInDocument(_ entries: [DocumentOutlineEntry]) {
        let id = currentDocumentEntryID(entries)
        guard documentSelection != id else { return }
        documentSelection = id
    }
}

private struct OutlineRow: View {
    var kind: OutlineItem.Kind
    var title: String
    var line: Int
    /// The file the item is in, when it isn't the one on screen, named in the tooltip.
    var fileName: String?

    var body: some View {
        NavigatorRow(systemImage: kind.systemImage, title: Text(title))
        .help(fileName.map { String(localized: "\(kind.accessibilityName) · \($0), line \(line)") } ?? String(localized: "\(kind.accessibilityName) · Line \(line)"))
        .accessibilityLabel(String(localized: "\(kind.accessibilityName): \(title)"))
    }
}

/// Problems found while typing and reported by TeX. Clicking one shows its source.
struct IssuesSidebar: View {
    var session: DocumentSession

    @AppStorage(SettingsKey.showsWarnings) private var showsWarnings = AppSettings.showsWarnings
    @AppStorage(SettingsKey.showsBadBoxes) private var showsBadBoxes = AppSettings.showsBadBoxes

    private func visible(_ issues: [Issue]) -> [Issue] {
        issues.filter { issue in
            switch issue.severity {
            case .error: true
            case .warning: showsWarnings
            case .badBox: showsBadBoxes
            }
        }
    }

    var body: some View {
        let live = visible(session.liveIssues)
        let typeset = visible(session.issues)
        Group {
            if live.isEmpty && typeset.isEmpty {
                emptyState
            } else {
                List {
                    if !live.isEmpty {
                        Section {
                            ForEach(live) { issue in
                                issueRow(issue)
                            }
                        } header: {
                            Text("Found While Typing")
                                .help(session.currentName)
                        }
                    }
                    // TeX's issues, by file, in the order TeX reported them.
                    ForEach(groups(of: typeset)) { group in
                        Section {
                            ForEach(group.issues) { issue in
                                issueRow(issue)
                            }
                        } header: {
                            if group.isFile {
                                NavigatorFileHeader(name: group.name, file: group.file)
                            } else {
                                Text(verbatim: group.name)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .fillsNavigator()
        .navigatorControls {
            HStack(spacing: 6) {
                Toggle(isOn: $showsWarnings) {
                    Label("Warnings", systemImage: "exclamationmark.triangle")
                }
                .help("Show warnings")
                Toggle(isOn: $showsBadBoxes) {
                    Label("Bad Boxes", systemImage: "rectangle.badge.xmark")
                }
                .help("Show overfull and underfull boxes")
                Spacer()
                Button {
                    session.isShowingLog = true
                } label: {
                    Label("Show Log", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(session.log.isEmpty && session.console.isEmpty)
                .help("Show the full TeX log")
            }
            .toggleStyle(.button)
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .frame(minHeight: NavigatorMetrics.barHeight - 10)
            .navigatorGlass()
        }
    }

    private func issueRow(_ issue: Issue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                session.reveal(issue)
            } label: {
                IssueRow(issue: issue)
            }
            .buttonStyle(.plain)
            // The whole message, however long.
            .help(issue.displayMessage)
            .contextMenu {
                Button("Copy Message") {
                    Pasteboard.copy(issue.displayMessage)
                }
            }
            if let fix = issue.fix {
                // Like an Xcode Fix-It, below the message so that keeps the row's width.
                Button(fix.title) {
                    session.apply(fix)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(fix.help)
                .padding(.leading, NavigatorMetrics.iconWidth + NavigatorMetrics.iconSpacing)
            }
        }
    }

    /// Issues grouped by the file they're in, named by its path in the project.
    private func groups(of issues: [Issue]) -> [IssueGroup] {
        var order: [String] = []
        var grouped: [String: [Issue]] = [:]
        for issue in issues {
            let name = fileTitle(of: issue)
            if grouped[name] == nil {
                order.append(name)
            }
            grouped[name, default: []].append(issue)
        }
        return order.map { name in
            let issues = grouped[name] ?? []
            return IssueGroup(name: name, isFile: issues.first?.source != nil, file: file(of: issues.first), issues: issues)
        }
    }

    private func file(of issue: Issue?) -> URL? {
        guard case .file(let url)? = issue?.source else { return nil }
        return url
    }

    private func fileTitle(of issue: Issue) -> String {
        switch issue.source {
        case .file(let url)?:
            if let folder = session.project?.folder {
                return ProjectFileKind.displayPath(of: url, from: folder)
            }
            return ProjectFileKind.displayName(of: url)
        case .currentDocument?:
            return session.displayName
        case nil:
            return String(localized: "TeX")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if session.allIssues.isEmpty && session.lastTypesetDate == nil {
            NavigatorMessage("Not Typeset Yet", message: "Problems found as you type and while typesetting appear here.")
        } else if session.allIssues.isEmpty {
            NavigatorMessage("No Issues", message: "TexLab and TeX found no problems.")
        } else {
            NavigatorMessage("No Issues Shown", message: "Show warnings and bad boxes with the buttons above.")
        }
    }
}

/// The issues of one file.
private struct IssueGroup: Identifiable {
    var name: String
    /// Whether the issues are in a file, rather than TeX's own.
    var isFile: Bool
    var file: URL?
    var issues: [Issue]

    var id: String { name }
}

/// An issue: how serious it is, what's wrong, and its line. The section names the file.
private struct IssueRow: View {
    var issue: Issue

    var body: some View {
        NavigatorRow(
            systemImage: issue.systemImage,
            tint: tint,
            title: Text(verbatim: issue.displayMessage),
            titleLines: 3,
            detail: issue.line.map { String($0) },
            keepsDetail: true,
            subtitle: issue.source == nil ? String(localized: "See the log") : nil
        )
        .accessibilityLabel("\(severityName): \(issue.displayMessage), \(locationDescription)")
        .accessibilityHint("Shows the source of this issue")
    }

    private var tint: Color? {
        switch issue.severity {
        case .error: .red
        case .warning: .orange
        case .badBox: nil
        }
    }

    private var severityName: String {
        switch issue.severity {
        case .error: String(localized: "Error")
        case .warning: String(localized: "Warning")
        case .badBox: String(localized: "Bad box")
        }
    }

    private var locationDescription: String {
        if let line = issue.line {
            return String(localized: "Line \(line)")
        }
        return issue.source == nil ? String(localized: "See the log") : String(localized: "No line")
    }
}
