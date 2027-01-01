//
//  ProjectSidebar.swift
//  TexLab
//

import AppKit
import Foundation
import SwiftUI

/// The project navigator, like Xcode's: the project folder's files and folders, with the
/// main file marked. The document's structure is the Outline navigator's. The list is
/// AppKit's sidebar outline (see `ProjectNavigatorOutline`); above it, the filter field
/// finds files by name and + adds files and folders.
struct ProjectSidebar: View {
    var session: DocumentSession

    @State private var filter = ""
    @State private var trashCandidates: [URL] = []
    @State private var errorMessage: String?
    /// A new folder, to name once the list shows it.
    @State private var folderToName: URL?

    var body: some View {
        Group {
            if let project = session.project {
                navigator(project)
            } else if session.fileURL == nil {
                NavigatorMessage("No Project", message: "Save this document in a folder to see the other files of its project and add parts, figures, images and bibliographies.") {
                    Button("Save…") {
                        NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .padding(.horizontal, NavigatorMetrics.barInset * 2)
                    .padding(.top, 10)
            }
        }
        .fillsNavigator()
        .confirmationDialog(trashTitle, isPresented: Binding(get: { !trashCandidates.isEmpty }, set: { if !$0 { trashCandidates = [] } })) {
            Button("Move to Trash", role: .destructive) {
                session.moveToTrash(trashCandidates)
                trashCandidates = []
            }
        } message: {
            Text("You can put items back from the Trash in the Finder.")
        }
        .alert("The file couldn’t be changed", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func navigator(_ project: ProjectSnapshot) -> some View {
        ProjectNavigatorOutline(
            session: session,
            project: project,
            filter: trimmedFilter,
            // External TexLab specialist
            shownURL: session.shownPicture?.url ?? session.fileURL,
            renameRequest: folderToName,
            actions: actions
        )
        // Over the list, which stays to keep its open folders.
        .overlay(alignment: .topLeading) {
            if !trimmedFilter.isEmpty && ProjectNavigatorCoordinator.matchingFiles(in: project, filter: trimmedFilter).isEmpty {
                NavigatorMessage.noMatches(for: trimmedFilter)
            }
        }
        .navigatorControls {
            HStack(spacing: 6) {
                NavigatorField("Filter", purpose: .filter, text: $filter, help: "Show only files whose name or folder contains this text")
                addMenu(project)
            }
        }
    }

    private var actions: ProjectNavigatorActions {
        ProjectNavigatorActions(
            newFile: { folder, kind in
                session.showNewFileSheet(kind, in: folder)
            },
            newFolder: { folder in
                newFolder(in: folder)
            },
            moveToTrash: { urls in
                trashCandidates = urls
            },
            showError: { error in
                errorMessage = error.localizedDescription
            },
            didBeginRenaming: {
                folderToName = nil
            }
        )
    }

    /// Makes “untitled folder” and lets the list name it, as the Finder does.
    private func newFolder(in folder: URL) {
        do {
            folderToName = try session.createFolder(named: String(localized: "untitled folder"), in: folder)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var trimmedFilter: String {
        filter.trimmingCharacters(in: .whitespaces)
    }

    private func addMenu(_ project: ProjectSnapshot) -> some View {
        Menu {
            Button("New File…") {
                session.showNewFileSheet(in: project.folder)
            }
            Button("Add Images…") {
                session.showNewFileSheet(.image, in: project.folder)
            }
            Button("New Folder") {
                newFolder(in: project.folder)
            }
        } label: {
            Image(systemName: "plus")
                .frame(width: NavigatorMetrics.barHeight, height: NavigatorMetrics.barHeight)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .glassEffect(.regular, in: .circle)
        .help("Add a file or folder to the project")
        .accessibilityLabel("Add")
    }

    private var trashTitle: String {
        trashCandidates.count == 1
            ? String(localized: "Move “\(trashCandidates[0].lastPathComponent)” to the Trash?")
            : String(localized: "Move \(trashCandidates.count) items to the Trash?")
    }
}
