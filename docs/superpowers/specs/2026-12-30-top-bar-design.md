# Top bar: design

Items marked **(user)** were asked for or chosen by the user; **(call)** marks the designer's own.

## Why

The reading window's controls are hard to recognise: "Books" does not look like a button, the chapter's
name does not look like a menu, and the voice and theme are buried in the Aa panel with everything else.
What a reader reaches for should be visible, and look like what it is.

## The bar

```
[Book title]  1. The River Bank ▾     [George (Kokoro) ▾] [sun/moon switch] [Reading] [Aa] [books icon + Books]
```

- **Title**: stays where it is, in inverse colours with a glowing border, in both themes **(user)**. That is
  a pill filled with the theme's text colour, with lettering in its background colour, and a soft glow **(call)**.
- **Chapter**: gets a triangle that shows it opens a menu **(user)**. In the open list another triangle marks
  the current chapter **(call)**. Opening the list still pauses the text.
- **Voice**: a drop-down menu. The first item is "None", which turns audio off **(user)**; the voices follow,
  then a note on where to get more **(call)**.
- **Theme**: a switch-like button with a sun and moon **(user)**. Until it is used, the theme follows the system.
- **Reading**: a new icon button opening a small panel with Lines above, Lines below and Wait after each
  paragraph **(user, choosing between two layouts)**.
- **Aa**: only Font and Size **(user)**.
- **Books**: gets an icon beside the word **(user)**. In a narrow window only the icon shows **(call)**.

Only one panel is open at a time, and Esc closes it **(call)**. During playback the buttons fade as now, but
not while a panel or menu is open; the title and chapter stay **(call)**. At the minimum width (620) the title
is shortened first, then the chapter **(call)**. The opening screen does not get the bar **(call)**.

## The bottom row

The "Read aloud" checkbox goes **(user)**. Speed takes its place **(user)**: one slider, in words a minute when
reading silently and as a multiple when aloud, each remembered separately, as now. Arrow keys always move
through the text here, never the slider **(call)**. The row stays visible while the slider is held.

## Voice behaviour

- The default is George (Kokoro) **(user)**, so a first launch reads aloud once Play is pressed. If George is
  not installed, the default is the best Apple voice, as today **(call)**.
- Saved choices are kept: with reading aloud saved as off, the menu shows "None" **(call)**.
- "None" keeps the last voice in the settings but shows as None. Picking any voice turns audio on with it.
- Changing the voice while playing restarts the sentence in the new voice; None carries on silently from
  the word being read, as turning the voice off does today.
- With no usable voice at all, only "None" is listed and reading is silent **(call)**.
- The list of voices is refreshed when a book opens and when the app comes to the front, since Aa no longer
  does it **(call)**.

## Approaches

1. **Speed in the bottom row, the rest behind a Reading icon (chosen by the user).** Speed is always at hand,
   for one more icon.
2. Everything not about fonts behind the new icon. A cleaner bottom row, but speed takes an extra click.

The bar is built by extending the app's own SwiftUI header **(call)**. A native macOS toolbar would bring
standard overflow, but fights the hidden title bar, the fading and the app's own colours.

## Not included

New themes, fonts or voices, changes to the opening screen, new keyboard shortcuts.

## Checking

The default voice and the settings' defaults and loading are tested in ReaderCore. The look is checked with
Debug snapshots in both themes, at the normal and minimum widths. The debug actions, README (with its pictures),
CLAUDE.md and the notes on defaults in the original design are updated to match.
