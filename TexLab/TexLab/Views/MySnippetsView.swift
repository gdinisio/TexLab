//
//  MySnippetsView.swift
//  TexLab
//
//  External TexLab specialist
//

import SwiftUI

/// Placeholder: the snippets group's view takes this file's place.
struct MySnippetsView: View {
    var session: DocumentSession

    var body: some View {
        ContentUnavailableView("My Snippets", systemImage: "text.badge.plus", description: Text("Pieces of LaTeX you use often, ready to insert."))
    }
}
