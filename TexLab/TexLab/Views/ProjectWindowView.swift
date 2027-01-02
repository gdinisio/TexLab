//
//  ProjectWindowView.swift
//  TexLab
//
//  Created by Giovanni Di Nisio on 25/09/2026.
//

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// The content of a project window: the navigators in the sidebar, and the source editor
/// beside the typeset PDF.
struct ProjectWindowView: View {
    @Bindable var session: DocumentSession
    /// The window's own toolbar identifier, so toolbars of different windows aren't linked.
    var toolbarID: String

    @AppStorage("showsPreview") private var showsPreview = true

    @AppStorage(SettingsKey.editorFontSize) private var fontSize = AppSettings.editorFontSize
    @AppStorage(SettingsKey.showsLineNumbers) private var showsLineNumbers = AppSettings.showsLineNumbers
    @AppStorage(SettingsKey.highlightsCurrentLine) private var highlightsCurrentLine = AppSettings.highlightsCurrentLine
    @AppStorage(SettingsKey.wrapsLines) private var wrapsLines = AppSettings.wrapsLines
    @AppStorage(SettingsKey.autoPairsBrackets) private var autoPairsBrackets = AppSettings.autoPairsBrackets
    @AppStorage(SettingsKey.autoClosesEnvironments) private var autoClosesEnvironments = AppSettings.autoClosesEnvironments
    @AppStorage(SettingsKey.indentWidth) private var indentWidth = AppSettings.indentWidth
    @AppStorage(SettingsKey.indentsWithSpaces) private var indentsWithSpaces = AppSettings.indentsWithSpaces
    @AppStorage(SettingsKey.checksSpelling) private var checksSpelling = AppSettings.checksSpelling
    @AppStorage(SettingsKey.suggestsCompletions) private var suggestsCompletions = AppSettings.suggestsCompletions
    @AppStorage(SettingsKey.showsStatusBar) private var showsStatusBar = AppSettings.showsStatusBar
    @AppStorage(SettingsKey.editorFontName) private var fontName = AppSettings.editorFontName
    @AppStorage(SettingsKey.editorLineSpacing) private var lineSpacing = AppSettings.editorLineSpacing
    @AppStorage(SettingsKey.syntaxTheme) private var themeName = AppSettings.syntaxTheme
    @AppStorage(SettingsKey.visualTypeface) private var visualTypeface = AppSettings.visualTypeface
    @AppStorage(SettingsKey.visualFontSize) private var visualFontSize = AppSettings.visualFontSize
    @AppStorage(SettingsKey.visualLimitsLineWidth) private var limitsLineWidth = AppSettings.visualLimitsLineWidth
    @AppStorage(SettingsKey.visualLineWidth) private var lineWidth = AppSettings.visualLineWidth
    @AppStorage(SettingsKey.rendersMathInEditor) private var rendersMath = AppSettings.rendersMathInEditor
    @AppStorage(SettingsKey.showsImagesInline) private var showsImages = AppSettings.showsImagesInline
    @AppStorage(SettingsKey.previewsWhileEditing) private var previewsWhileEditing = AppSettings.previewsWhileEditing
    @AppStorage(SettingsKey.offersMissingPackages) private var offersMissingPackages = AppSettings.offersMissingPackages
    @AppStorage(SettingsKey.showsLiveIssues) private var showsLiveIssues = AppSettings.showsLiveIssues

    var body: some View {
        NavigationSplitView(columnVisibility: $session.columnVisibility) {
            SidebarView(session: session)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 420)
        } detail: {
            PaneSplitView(showsTrailing: session.isPreviewVisible, autosaveName: "TexLabEditorPreviewSplit") {
                editorColumn
            } trailing: {
                PreviewPane(session: session)
            }
            // The content's toolbar, so no tool or space ever sits over the sidebar.
            .toolbar(id: toolbarID) {
                EditorToolbar(session: session)
            }
        }
        .frame(minWidth: 640, minHeight: 400)
        .focusedSceneValue(\.documentSession, session)
        .sheet(isPresented: $session.isShowingLog) {
            LogView(session: session)
        }
        .sheet(isPresented: $session.isShowingTableSheet) {
            TableSheet(session: session)
        }
        // External TexLab specialist
        .sheet(isPresented: $session.isShowingPlotSheet) {
            PlotSheet(session: session)
        }
        .sheet(isPresented: $session.isShowingGoToLine) {
            GoToLineSheet(session: session)
        }
        .sheet(isPresented: $session.isShowingNewFileSheet) {
            NewFileSheet(session: session)
        }
        .sheet(isPresented: $session.isShowingPackagePicker) {
            PackagePicker(session: session) {
                session.isShowingPackagePicker = false
            }
        }
        // External TexLab specialist
        .snippetSheets(session)
        .fileExporter(
            isPresented: $session.isExportingPDF,
            document: session.isExportingPDF ? session.pdfExportDocument : nil,
            contentType: .pdf,
            defaultFilename: session.pdfName
        ) { _ in }
        .onAppear {
            session.isPreviewVisible = showsPreview
            session.start()
        }
        .onChange(of: session.projectName, initial: true) {
            // The document system sets the title, asking the window controller for it.
            session.windowController?.synchronizeWindowTitleWithDocumentName()
        }
        .onChange(of: session.isPreviewVisible) { _, newValue in
            showsPreview = newValue
        }
        .onChange(of: rendersMath) {
            session.livePreviewSettingDidChange()
        }
        .onChange(of: previewsWhileEditing) {
            session.livePreviewSettingDidChange()
        }
        .onChange(of: showsLiveIssues) {
            session.checkLiveIssues()
        }
        .onChange(of: offersMissingPackages) {
            session.checkLiveIssues()
        }
    }

    private var editorColumn: some View {
        VStack(spacing: 0) {
            if session.project != nil || session.documents.count > 1 || session.preambleState != nil {
                EditorFileBar(session: session)
            }
            ZStack {
                SourceEditor(configuration: editorConfiguration, session: session, isHidden: session.showsBibliographyEditor || session.shownPicture != nil || session.documentSetup != nil)
                if session.showsBibliographyEditor {
                    BibliographyEditor(session: session)
                }
                // External TexLab specialist
                if let setup = session.documentSetup {
                    DocumentSetupView(session: session, setup: setup)
                }
                if let picture = session.shownPicture {
                    PictureViewer(session: session, picture: picture)
                }
            }
            if showsStatusBar {
                StatusBar(session: session)
            }
        }
        // Kept apart from the window's file exporter; SwiftUI presents one file panel per view.
        .fileImporter(isPresented: $session.isImportingImage, allowedContentTypes: [.image, .pdf]) { result in
            if case .success(let url) = result {
                session.insertImportedImage(url)
            }
        }
    }

    private var editorConfiguration: EditorConfiguration {
        EditorConfiguration(
            fontSize: AppSettings.clampedFontSize(fontSize),
            fontName: fontName,
            lineSpacing: lineSpacing,
            themeName: themeName,
            showsLineNumbers: showsLineNumbers,
            highlightsCurrentLine: highlightsCurrentLine,
            wrapsLines: wrapsLines,
            autoPairsBrackets: autoPairsBrackets,
            autoClosesEnvironments: autoClosesEnvironments,
            indentWidth: indentWidth,
            indentsWithSpaces: indentsWithSpaces,
            checksSpelling: checksSpelling,
            suggestsCompletions: suggestsCompletions,
            mode: session.effectiveEditorMode,
            visualTypeface: VisualTypeface(rawValue: visualTypeface) ?? .serif,
            visualFontSize: visualFontSize,
            limitsLineWidth: limitsLineWidth,
            lineWidth: lineWidth,
            rendersMath: rendersMath,
            showsImages: showsImages,
            previewsWhileEditing: previewsWhileEditing
        )
    }
}

extension FocusedValues {
    /// The session of the focused document window, for menu commands.
    @Entry var documentSession: DocumentSession?
}
