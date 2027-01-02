# Work log

What was done, and what was learned that the code alone doesn't say. Newest first.

## 2027-01-02 — Formula previews that stayed (v1.66)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Worth knowing

- The editing preview remembers the range it belongs to. Text typed at the edge of that range
  counted as part of it, so the range grew with every letter.
- An analysis that finds the same formulas as before must still tidy the preview up.
  `editingPreviewSourceWasAnalysed()` runs after every one, once formulas and elements are both set.

## 2027-01-02 — Tables and figures by hand (v1.65)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Worth knowing

- `InPlaceEditing` holds the table or picture being changed, and previews of references stay
  away while it does. The table's source is changed cell by cell, so its spacing is kept.
- Everything on the `wip/` branches is merged.

### Left open

- Cells show LaTeX, not its result. Tables with more than 1,000 cells open as source.
- Resizing a picture drops its `height`, which would distort it.

## 2027-01-02 — Document Setup (v1.64)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Worth knowing

- `Preamble` reads the preamble into parts that keep their place in the source, and
  `PreambleDraft` changes only those, so text it doesn't know stays as it was.
- `PackageLibrary` reads TeX Live's own package list and the `.sty` files for what is inside.
- 899 variants of the settings were typeset. The errors left come from removing a package that
  is in use or changing a used command's blanks, which it warns of, and natbib in letters.

### Left open

- `\def` and `\declaretheorem` are shown but can't be changed. Environments can't be edited,
  and commands have no preview.

## 2027-01-02 — The freeze on opening a picture (v1.63)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

| Seen | Cause | Fixed in |
|---|---|---|
| TexLab stops responding when a picture opens | The editor was hidden while it still had the keyboard, and AppKit's search for the next view to focus could go round forever. It now gives the keyboard up first. | `SourceEditor.updateNSView` |

## 2027-01-02 — Real numbers and own commands (v1.62)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Worth knowing

- Numbers are read from the main file's `.aux`, never a chapter's typeset alone, and compared
  with the source that was typeset to tell which may be out of date (`Numbers/`).
- A figure's caption number is part of what is typeset, so a figure waits until the numbers have
  been read. While a new number is typeset its old image stays.

### Left open

- Several numbered lines of one formula show a range, such as (2)–(4). `\pageref` shows the
  number only.
- Once, in a busy test, formulas inside own commands sat too high. It didn't happen again.
- Each analysis takes about 25 ms longer in a file of 100 KB.

## 2027-01-02 — Slow plots (v1.61)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Found and fixed

| Seen | Cause | Fixed in |
|---|---|---|
| Plots stay as source for a minute, or for good | Up to 24 drawings shared one TeX run, which shows nothing until it ends and stops at 60 s. Each plot was typeset twice, as the figure and as the picture in it. Plots now go two to a run, figures first. | `DocumentSession+Math` |

### Left open

- A picture that uses a value its figure sets outside it can't be typeset alone, so it has no
  preview of its own while it's edited. The figure shows.

## 2027-01-02 — Final Check (v1.60)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Worth knowing

- It is a floating panel, not a sheet, so the text can be put right while it is open.
- It typesets in its own build folder (the project's, with `-check`), emptied each time, so
  nothing left from an earlier run hides a fault.

### Left open

- It doesn't say when an exercise has no solution. Names in theorem titles can be reported
  as spelling.

## 2027-01-01 — Snippets (v1.59)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Worth knowing

- `SnippetSource` makes snippets from the project's own environments, `SnippetDetector` finds
  what is typed often, and `SnippetStore` keeps what the writer saved.
- A trigger without its backslash works only alone on a line, and only with Tab, so that
  Return stays a new line.

## 2027-01-01 — Plots, and chapters opened alone (v1.58)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Found and fixed

| Seen | Cause | Fixed in |
|---|---|---|
| A chapter opens with dozens of errors | It was typeset as the window opened, before the project scan had found its main file. It now waits for the scan, up to 5 s. | `typeset(knowsProject:)` |
| The main file isn't found in a folder with two names, such as `/tmp` | One path was shortened and the other wasn't. | `ProjectIndex.fileIncluding` |

### Left open

- A plot already in the text can't be opened in the sheet again. Very fast wiggles, such as
  `sin(1/x)` near 0, are approximate.

## 2027-01-01 — Previews of references (v1.57)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Worth knowing

- `ReferenceHover` follows the pointer and shows the popover, `ReferencePreviewer` gathers
  what it shows, `ReferencePreview` reads it from the source and `ReferencePreviewView` draws it.
- What is under the pointer is found from the layout, not from where drawings were last
  drawn: the layout manager only knows those drawn since the last change.
- The popover closes itself by looking where the pointer is, since leaving the window or the
  popover doesn't always send an event.

### Found and fixed

| Seen | Cause | Fixed in |
|---|---|---|
| A click on a label misses after an edit | Labels were looked up by where they were last drawn, which each edit cleared, and only what changed is drawn again. They are now found from the layout. | `PresentationLayoutManager.replacement(at:)` |

### Left open

- Equation and theorem numbers aren't in the preview, and labels made by a document's own
  commands count as missing.

## 2027-01-01 — Figures, flat artwork, the document's commands, the sidebar (v1.56)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Found and fixed

| Seen | Cause | Fixed in |
|---|---|---|
| Figures don't open | ⌘-click sent pictures to the text document opener, and didn't look in `\graphicspath`. One click in the navigator did nothing. They now show in the window. | `DocumentSession+Pictures`, `PictureViewer`, `resolveFile` |
| The sidebar goes blank in Find | The message of an empty navigator has a fixed height, which reached the split view as its minimum. It grew taller than the window and was centred in it, so its top was out of sight. | `fillsNavigator` |
| `\mytitle` shows as a command | Commands without arguments that stand for plain text weren't read. Ones with maths or other commands in them still show as source. | `VisualCatalog.texts`, `VisualLabel.Kind.value` |

### Worth knowing

- A view with `fixedSize` in a navigator needs `minHeight: 0` around it.
- `PDFView` draws in the background, so it is blank in a captured view. `PictureViewer` draws
  its pages itself, which also shows in tests.
- In Dark Mode, artwork with a picture placed in it stays on white: turning its lightness
  round would spoil a photo.

### Left open

- AppKit logs a reentrant `NSTableView` delegate call when search results appear. It was there
  before, with no visible fault.

## 2027-01-01 — Visual editor: crashes, margins, previews (v1.55)

*By: External TexLab specialist. Code changed is marked `// External TexLab specialist`.*

### Asked for

Crashes in the Visual editor, also on Select All; text that only fits its column after the
divider is moved; previews that cover the text.

### Found and fixed

| Seen | Cause | Fixed in |
|---|---|---|
| Crashes while hovering or clicking | The gutter was "not an accessibility element", so a scroll view asked for its children put nil in an array. The exception, swallowed on its way through Swift frames, can leave Swift's record of the running task broken, and a later event crashes. | `LineNumberRulerView` |
| Text and formulas in old positions | Only changed characters were laid out again. A hidden line break joins two paragraphs, and both need it. | `PresentationLayoutManager.relayout` |
| Formulas past the edge or over text | `boundingRect(forGlyphRange:)` is wrong when a line breaks inside a formula's hidden source. | `PresentationLayoutManager.drawGlyphs` |
| Uneven bullets | TextKit puts null glyphs that start a line on the line before, so the item got the indent of a continuation line. | `startsParagraph`, `styleHiddenLines` |
| Raw markup on opening | The first analysis could finish before there was a text view. | `DocumentSession.start` |
| No drawing in a file has a preview | One drawing made TeX stop, which left no PDF for any of them. That one is now left out and the rest run again. | `MathRenderer.render` |
| Previews over the text | They floated. The text now keeps room for them. | `EditingPreview`, `setRoom` |

The Select All crash was never reproduced. The accessibility exception is the best
explanation found, not a proven one. The other crash reports of 31 December are the
end-of-file crash fixed in v1.54.

### Worth knowing

- Hide a ruler from accessibility with `setAccessibilityHidden(true)`, never
  `setAccessibilityElement(false)`.
- The preview's room is added in `shouldSetLineFragmentRect`. The delegate's
  `paragraphSpacingAfterGlyphAt` didn't work out: the last line can also hold the hidden
  start of the next paragraph.
- Layout is contiguous now. With non-contiguous layout TextKit guesses where text it hasn't
  reached is, and drawings and gutter numbers drift apart.
- Place drawings with the line fragment and `location(forGlyphAt:)`.

### Testing

- Test on copies, never on someone's own documents.
- Tests that copy or cut need a pasteboard of their own, or they replace the user's clipboard.
- Test windows must not take focus. Early runs took a few of the user's keystrokes and
  raised "document could not be opened" alerts. Later ones ran off screen, without
  activating, one at a time and at low priority.
- A mouse-down sent without a mouse-up waits for ever in AppKit's tracking loop, which looks
  like a hang of the app.

### Results

With everything merged, on copies of a real project, in both editors:

- Random use (487 steps of typing, clicking, undo, resizing, switching files): no crash, no
  exception, no line out of place.
- Select All, then cut, paste, type over, delete, indent and undo: no crash or exception.
- Previews: 12 of 12 shown in each of three files (the one with drawings after the
  `MathRenderer` fix); none covered a line of text.
- Margins at three pane widths, four files: nothing past the edge. The only uneven lists
  have labels wider than their indent, which LaTeX sets the same way.
- The Debug build succeeds with no new warnings.

### Left open

- `\item$x$`, without a space, may sit about 4 pt left of the items around it.
- `PackagePrompt` still uses `boundingRect`.
- The preview of a drawing longer than the window is below its source, so out of sight while
  its first lines are edited.
