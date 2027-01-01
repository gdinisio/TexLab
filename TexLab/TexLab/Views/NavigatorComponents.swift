//
//  NavigatorComponents.swift
//  TexLab
//

import Foundation
import SwiftUI

/// The measures every navigator shares, SwiftUI's lists and the AppKit file list alike, so
/// icons and names keep their columns from one navigator to the next.
enum NavigatorMetrics {
    /// From the sidebar's edges to the bars at its top.
    static let barInset: CGFloat = 10
    /// The height of a bar of Liquid Glass.
    static let barHeight: CGFloat = 26
    /// The column icons are centred in, and the size of their symbols.
    static let iconWidth: CGFloat = 18
    static let iconSize: CGFloat = 13
    /// From the icon to the name.
    static let iconSpacing: CGFloat = 5
}

extension Font {
    /// A row's quieter text: where something is, or a second line.
    static var navigatorDetail: Font { .subheadline }
}

extension View {
    /// A navigator's search or filter field, or its row of buttons: a capsule of Liquid
    /// Glass that floats over the list, like the navigator bar.
    func navigatorGlass() -> some View {
        padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: .capsule)
    }

    /// Fills the navigator from its top leading corner, where every navigator starts.
    func fillsNavigator() -> some View {
        // External TexLab specialist
        // No minimum height of its own: a message's, its text wrapped as narrow as it goes,
        // can be taller than the window, and pushes the sidebar's top out of sight.
        frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Puts a navigator's controls in their one place: below the navigator bar, at the
    /// leading edge, with the list scrolling under them.
    func navigatorControls<Controls: View>(@ViewBuilder _ controls: () -> Controls) -> some View {
        let content = controls()
        return safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NavigatorMetrics.barInset)
            .padding(.top, 2)
            .padding(.bottom, 6)
        }
    }

    /// How a picker that chooses what a navigator lists looks.
    func navigatorScope() -> some View {
        pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .glassEffect(.regular, in: .capsule)
    }
}

/// What a navigator's field does with its text.
enum NavigatorFieldPurpose {
    /// Narrows the list below it.
    case filter
    /// Finds what the list below it shows.
    case search

    var systemImage: String {
        switch self {
        case .filter: "line.3.horizontal.decrease"
        case .search: "magnifyingglass"
        }
    }
}

/// The filter or search field of a navigator, with a button that clears it and room for an
/// accessory at its end.
struct NavigatorField<Accessory: View>: View {
    private var purpose: NavigatorFieldPurpose
    private var prompt: LocalizedStringKey
    @Binding private var text: String
    private var helpText: LocalizedStringKey
    private var focusRequest: Int?
    private var accessory: Accessory

    @FocusState private var isFocused: Bool

    /// The field takes the keyboard when it appears and whenever `focusRequest` changes,
    /// unless that is nil.
    init(_ prompt: LocalizedStringKey, purpose: NavigatorFieldPurpose, text: Binding<String>, help: LocalizedStringKey, focusRequest: Int? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.prompt = prompt
        self.purpose = purpose
        _text = text
        helpText = help
        self.focusRequest = focusRequest
        self.accessory = accessory()
    }

    /// A filter in use is easy to forget, so its symbol takes the accent colour.
    private var isFiltering: Bool {
        purpose == .filter && !text.isEmpty
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: purpose.systemImage)
                .foregroundStyle(isFiltering ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .help(helpText)
            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
                .accessibilityLabel("Clear")
            }
            accessory
        }
        .frame(minHeight: NavigatorMetrics.barHeight - 10)
        .navigatorGlass()
        .onChange(of: focusRequest, initial: true) {
            if focusRequest != nil {
                isFocused = true
            }
        }
    }
}

extension NavigatorField where Accessory == EmptyView {
    init(_ prompt: LocalizedStringKey, purpose: NavigatorFieldPurpose, text: Binding<String>, help: LocalizedStringKey) {
        self.init(prompt, purpose: purpose, text: text, help: help) {
            EmptyView()
        }
    }
}

/// A row's icon, in the column all navigators share: grey, or in the colour of what it
/// stands for. The colour gives way to the selection's when the row is highlighted.
struct NavigatorIcon: View {
    var systemImage: String
    var tint: Color?
    var size: CGFloat = NavigatorMetrics.iconSize

    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size))
            .foregroundStyle(style)
            .frame(width: NavigatorMetrics.iconWidth)
            .accessibilityHidden(true)
    }

    private var style: AnyShapeStyle {
        guard let tint else { return AnyShapeStyle(.secondary) }
        return backgroundProminence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(tint)
    }
}

/// A row of a navigator: an icon, a title, where it is in grey at the trailing edge and,
/// for some, a second line under the title.
struct NavigatorRow: View {
    var systemImage: String?
    var tint: Color?
    var title: Text
    var titleLines = 1
    var truncation: Text.TruncationMode = .tail
    var detail: String?
    /// Whether the detail is shown whole, as line numbers are, rather than giving way to
    /// the title in a narrow sidebar.
    var keepsDetail = false
    var subtitle: String?
    var subtitleLines = 1

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NavigatorMetrics.iconSpacing) {
            if let systemImage {
                NavigatorIcon(systemImage: systemImage, tint: tint)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    title
                        .lineLimit(titleLines)
                        .truncationMode(truncation)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    Spacer(minLength: 6)
                    if let detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .font(.navigatorDetail.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: keepsDetail, vertical: false)
                            .layoutPriority(keepsDetail ? 2 : 0)
                    }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.navigatorDetail)
                        .foregroundStyle(.secondary)
                        .lineLimit(subtitleLines)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The header of a file's section: its icon in its kind's colour, as in the project
/// navigator, and its name. A document that isn't saved yet has the LaTeX icon.
struct NavigatorFileHeader: View {
    var name: String
    var file: URL?

    var body: some View {
        HStack(spacing: NavigatorMetrics.iconSpacing) {
            NavigatorIcon(systemImage: systemImage, tint: kind.tintColor, size: 11)
            Text(verbatim: name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(file?.filePath ?? name)
        .accessibilityElement(children: .combine)
    }

    private var kind: ProjectFileKind {
        file.map { ProjectFileKind(url: $0, isDirectory: false) } ?? .latex
    }

    private var systemImage: String {
        file.map { ProjectFileKind.systemImage(for: $0) } ?? kind.systemImage
    }
}

/// What a navigator with nothing to list says, where its first rows would be.
struct NavigatorMessage<Actions: View>: View {
    private var title: LocalizedStringKey
    private var message: LocalizedStringKey
    private var actions: Actions

    init(_ title: LocalizedStringKey, message: LocalizedStringKey, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
            actions
                .padding(.top, 6)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, NavigatorMetrics.barInset * 2)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension NavigatorMessage where Actions == EmptyView {
    init(_ title: LocalizedStringKey, message: LocalizedStringKey) {
        self.init(title, message: message) {
            EmptyView()
        }
    }

    /// Nothing in the list matches what was typed.
    static func noMatches(for text: String) -> NavigatorMessage {
        NavigatorMessage("No Results", message: "Nothing matches “\(text)”.")
    }
}
