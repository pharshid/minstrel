# Reading appearance

Open Aa → Fonts → Import. Put a trusted single-face TTF or OTF in this app’s Documents using iTunes File Sharing. The importer also checks Documents/Inbox. Tap the file and choose its face from the list. Import each italic, bold or bold italic sibling separately. Missing glyphs use Core Text fallback. If an imported family lacks an emphasized face, the built-in typeface supplies the emphasis. A missing font reverts to the book’s built-in typeface. Pick a built-in typeface to stop using an imported font.

The app keeps a private, SHA-256 deduplicated copy in Application Support/ReaderFonts and registers the font only for this process. Each face can be up to 16 MiB. The library holds up to 24 faces and 64 MiB total. Import adds to the library immediately. Canceling the appearance sheet discards the book selection.

## Custom CSS

Open Aa → Custom CSS, type a rule or tap Example. A sample heading and two paragraphs of class `lead` update after a short pause. An invalid rule keeps the last valid preview visible and disables Save. Cancel leaves the appearance draft alone. Reset clears the editor. Save updates the draft, then Done commits this book’s changes after a successful native reflow. Cancel in Reading appearance discards all draft changes.

```css
p { line-height: 1.4; margin-bottom: 8pt; }
p.lead { font-weight: bold; color: #173d65; }
h1 { text-align: center; font-family: Palatino; }
```

A sheet can contain up to 64 rules and 8 KiB of UTF-8. Use one element, class or element.class selector per rule. Class names are case-sensitive ASCII with letters, digits, underscores and hyphens, beginning with a letter or underscore, up to 63 characters. These elements are supported.

```
body section article aside div p blockquote span em strong i b a li ol ul
h1 h2 h3 h4 h5 h6 pre code figcaption dt dd small sup sub td th
```

| Property | Accepted values |
| --- | --- |
| font-family | Libron, Georgia, Palatino, Helvetica, serif (Georgia), sans-serif (Helvetica). Use a single unquoted name. |
| font-size | 12–64pt, equivalent px, 0.75–2.5em or 75–250% relative to the reader run. The result stays within 12–64pt. |
| font-weight | normal, bold, 400, 700 |
| font-style | normal, italic |
| color | #RGB or #RRGGBB |
| text-align | left, right, center, justify |
| line-height | 1–2.5 or 100–250% |
| margin-top, margin-right, margin-bottom, margin-left | 0, 0–96pt, equivalent px or 0–4em. Vertical margins set paragraph spacing. Horizontal insets cap at 64pt, vertical spacing at 96pt. |
| margin | One to four lengths in CSS order, starting at the top and moving clockwise. |

One px equals 0.75pt. Use block elements for paragraph properties. Text attributes come from the publisher, then reader settings, then this overlay. Element.class outranks class, which outranks element. Later declarations win ties. Nested elements inherit the nearest specified value for each property. Relative values are applied once to the underlying reader run, and margins are paragraph attributes. Styles never insert, remove or change text. The accessibility Bold Text setting takes precedence when available. Link colors stay intact. Colors with contrast below 4.5 to 1 against the current theme fall back to the reader’s color.

Imports, scripts, external resources, selector lists, pseudo-elements, display, visibility, content, transformations and all other syntax outside this subset are unsupported. Versioned preferences store the CSS and selected font ID separately from the publication. A malformed saved sheet falls back to the previous valid overlay if available.
