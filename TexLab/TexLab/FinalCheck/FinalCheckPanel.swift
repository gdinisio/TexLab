//
//  FinalCheckPanel.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import Foundation
import SwiftUI

// External TexLab specialist
/// The window the final check is in: over the preview, beside the text it is about, and out
/// of the way when TexLab is.
final class FinalCheckPanel: NSPanel, NSWindowDelegate {
    private weak var controller: FinalCheckController?

    init(controller: FinalCheckController, session: DocumentSession) {
        self.controller = controller
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 620), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        title = String(localized: "Final Check")
        if let name = session.projectName { subtitle = name }
        isFloatingPanel = true
        hidesOnDeactivate = true
        // The editor keeps the keyboard while the list is clicked.
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        minSize = NSSize(width: 340, height: 320)
        delegate = self
        let host = NSHostingController(rootView: FinalCheckView(controller: controller, session: session))
        host.sizingOptions = []
        contentViewController = host
        setContentSize(NSSize(width: 420, height: 620))
    }

    /// Beside the project's window if the screen has room there, or else over its preview.
    func place(beside window: NSWindow?) {
        guard let window, let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let gap: CGFloat = 8
        var origin = NSPoint(x: window.frame.maxX + gap, y: window.frame.maxY - frame.height)
        if origin.x + frame.width > screen.maxX {
            origin.x = min(window.frame.maxX, screen.maxX) - frame.width - 16
            origin.y -= 64
        }
        origin.y = max(origin.y, screen.minY + gap)
        setFrameOrigin(origin)
    }

    func windowWillClose(_ notification: Notification) {
        controller?.panelDidClose()
    }
}

/// The final check: the verdict, a few facts, and what to look at.
struct FinalCheckView: View {
    var controller: FinalCheckController
    var session: DocumentSession

    @State private var showsIgnored = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 340, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
    }

    // MARK: - The verdict

    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let stage = controller.stage {
                HStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Checking the document")
                            .font(.headline)
                        Text(verbatim: stage.title)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                ProgressView(value: Double(stage.rawValue), total: Double(FinalCheckStage.allCases.count))
                    .accessibilityHidden(true)
            } else if let verdict = controller.verdict {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: Self.symbol(verdict.level))
                        .font(.system(size: 28))
                        .foregroundStyle(Self.color(verdict.level))
                        .frame(width: 30)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: verdict.title)
                            .font(.headline)
                        Text(verbatim: verdict.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                if controller.isOutOfDate {
                    Label("The document has changed since this check.", systemImage: "clock.arrow.circlepath")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if let report = controller.report { facts(report) }
            } else {
                Text("The check was stopped.")
                    .font(.headline)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func symbol(_ level: FinalCheckVerdict.Level) -> String {
        switch level {
        case .ready: "checkmark.seal.fill"
        case .almost: "exclamationmark.circle.fill"
        case .notReady: "xmark.octagon.fill"
        }
    }

    private static func color(_ level: FinalCheckVerdict.Level) -> Color {
        switch level {
        case .ready: .green
        case .almost: .orange
        case .notReady: .red
        }
    }

    private func facts(_ report: FinalCheckReport) -> some View {
        HStack(alignment: .top, spacing: 0) {
            fact("Pages", report.facts.pages.map { $0.formatted() } ?? "–")
            fact("Words", report.facts.words.formatted())
            fact("PDF Size", report.facts.fileSize.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "–")
            if let date = report.facts.pdfDate {
                fact("PDF Made", date.formatted(Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.day().month().hour().minute()))
            } else if let date = session.lastTypesetDate, session.pdfDocument != nil {
                // Only the preview has a PDF, from before whatever went wrong.
                fact("Old PDF", date.formatted(.dateTime.day().month().hour().minute()))
            } else {
                fact("PDF Made", "–")
            }
        }
    }

    private func fact(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - The list

    @ViewBuilder
    private var content: some View {
        let findings = controller.findings
        let ignored = controller.ignoredFindings
        if findings.isEmpty && ignored.isEmpty {
            ContentUnavailableView {
                Label(controller.stage != nil ? "Checking…" : controller.report == nil ? "Not Checked" : "Nothing to Fix", systemImage: controller.report == nil ? "doc.text.magnifyingglass" : "checkmark.circle")
            } description: {
                Text(controller.stage != nil ? "What needs a look will be listed here." : controller.report == nil ? "Choose Check Again to look over the whole document." : "No errors, broken references, leftovers or misspelled words.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(FinalCheckFinding.Severity.allCases, id: \.self) { severity in
                        let group = findings.filter { $0.severity == severity }
                        if !group.isEmpty {
                            Section {
                                ForEach(group) { finding in
                                    row(finding, isIgnored: false)
                                }
                            } header: {
                                Text(verbatim: "\(severity.title) (\(group.count))")
                            }
                        }
                    }
                    if !ignored.isEmpty {
                        Section(isExpanded: $showsIgnored) {
                            ForEach(ignored) { finding in
                                row(finding, isIgnored: true)
                            }
                        } header: {
                            Text("Ignored (\(ignored.count))")
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                // The old list stays readable, but dimmed, during another check.
                .opacity(controller.stage == nil ? 1 : 0.5)
                .onChange(of: controller.selection) { _, selection in
                    if let selection { proxy.scrollTo(selection) }
                }
            }
        }
    }

    private func row(_ finding: FinalCheckFinding, isIgnored: Bool) -> some View {
        FinalCheckRow(controller: controller, session: session, finding: finding, isIgnored: isIgnored)
    }

    // MARK: - The buttons

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                controller.step(by: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .help("Show the previous finding")
            .accessibilityLabel("Previous Finding")
            .disabled(controller.findings.allSatisfy(\.locations.isEmpty))
            Button {
                controller.step(by: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .help("Show the next finding")
            .accessibilityLabel("Next Finding")
            .disabled(controller.findings.allSatisfy(\.locations.isEmpty))
            Spacer(minLength: 8)
            Button("Export PDF…") {
                controller.exportPDF()
            }
            .disabled(!controller.canExport)
            .help(controller.isOutOfDate ? "Check again first, so the PDF has your latest changes" : "Save the PDF this check made")
            if controller.stage != nil {
                Button("Cancel", role: .cancel) {
                    controller.cancel()
                }
                .keyboardShortcut(.cancelAction)
            } else {
                Button("Check Again") {
                    controller.check()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }
}

/// One finding: what it is, where, and what can be done about it here.
private struct FinalCheckRow: View {
    var controller: FinalCheckController
    var session: DocumentSession
    var finding: FinalCheckFinding
    var isIgnored: Bool

    private var isSelected: Bool { controller.selection == finding.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                controller.reveal(finding)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: finding.topic.systemImage)
                        .foregroundStyle(tint)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: finding.message)
                            .foregroundStyle(controller.visited.contains(finding.id) && !isSelected ? .secondary : .primary)
                            .lineLimit(4)
                        if let detail = finding.detail {
                            Text(verbatim: detail)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                        if let place = placeText {
                            Text(verbatim: place)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityText)
            .accessibilityHint(finding.locations.isEmpty ? "" : String(localized: "Shows it in the editor"))
            if isSelected || isIgnored { actions }
        }
        .padding(.vertical, 3)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear))
                .padding(.horizontal, 8)
        )
        .contextMenu {
            if isIgnored {
                Button("Stop Ignoring") { controller.stopIgnoring(finding) }
            } else {
                if finding.word != nil {
                    Button("Learn Spelling") { controller.learnSpelling(of: finding) }
                }
                Button("Ignore") { controller.ignore(finding) }
                    .disabled(!finding.canBeIgnored)
            }
            if finding.locations.count > 1 {
                Menu("Places") { places }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if isIgnored {
                Button("Stop Ignoring") { controller.stopIgnoring(finding) }
            } else {
                if finding.canBeIgnored {
                    Button("Ignore") { controller.ignore(finding) }
                        .help("Don’t list this again for this project")
                }
                if finding.word != nil {
                    Button("Learn Spelling") { controller.learnSpelling(of: finding) }
                        .help("Add the word to your Mac’s dictionary, for every app")
                }
                if finding.locations.count > 1 {
                    Menu {
                        places
                    } label: {
                        Text("Place \(controller.placeIndex + 1) of \(finding.locations.count)")
                    }
                    .fixedSize()
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.leading, 26)
    }

    private var places: some View {
        ForEach(Array(finding.locations.prefix(60).enumerated()), id: \.offset) { index, location in
            Button {
                controller.reveal(finding, place: index)
            } label: {
                Text(verbatim: [name(of: location), location.name].compactMap { $0 }.joined(separator: " – "))
            }
        }
    }

    private var tint: Color {
        switch finding.severity {
        case .mustFix: .red
        case .worthALook: .orange
        case .note: .secondary
        }
    }

    private var placeText: String? {
        let index = isSelected ? controller.placeIndex : 0
        guard finding.locations.indices.contains(index) else { return nil }
        let first = name(of: finding.locations[index])
        let others = finding.locations.count - 1
        return others == 0 ? first : others == 1 ? String(localized: "\(first) and 1 more place") : String(localized: "\(first) and \(others) more places")
    }

    /// The file as the bar above the editor names it, and the line.
    private func name(of location: FinalCheckFinding.Location) -> String {
        guard let file = location.file else { return String(localized: "Line \(location.line)") }
        let name = session.project.map { ProjectFileKind.displayPath(of: file, from: $0.folder) } ?? ProjectFileKind.displayName(of: file)
        return String(localized: "\(name), line \(location.line)")
    }

    private var accessibilityText: String {
        [finding.severity.title, finding.message, finding.detail, placeText].compactMap { $0 }.joined(separator: ", ")
    }
}
