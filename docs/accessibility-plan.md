# Accessibility plan

Audit of 2026-12-26: axe-core 4.10 (WCAG 2.2 AA + best practice) on 21 pages
(dark) and 6 (light), Chromium accessibility-tree review (what a screen
reader announces), and a Playwright keyboard pass at desktop and phone width.
No real screen reader (Orca/NVDA) was run; do that after the fixes land.

Already fine: native `<dialog>` modals, `aria-hidden` icons, named icon
buttons, menu/select roles and arrow keys, a global `:focus-visible` ring,
`prefers-reduced-motion`, `aria-current` in the sidebar nav, offline banner
as `role=alert`.

## Work packages

Split by file so they can run in parallel without touching the same code.

### A. App shell (`layouts/app.html.heex`, `layouts/root.html.heex`, `layouts.ex`, `assets/js/app.js` outside PageSlider)

- [x] A1. Off-canvas sidebar is focusable and announced while hidden on
      phones. Make it `inert` while closed below `lg`; toggle button gets
      `aria-expanded` + `aria-controls="sidebar"`.
- [x] A2. "Skip to main content" link as first focusable element; `<main>`
      gets `id="main"` and `tabindex="-1"`.
- [x] A3. LiveView navigation leaves focus on `<body>`; move focus to the
      page `h1` (or `#main`) after `phx:page-loading-stop` on navigate, not
      on patch, so the new page is announced.
- [x] A4. Navbar search: real accessible name (`aria-label`); results list
      gets combobox/listbox semantics or at least a polite live count
      ("3 results"); the `Ctrl K` hint is `aria-hidden` (use
      `aria-keyshortcuts` on the input).
- [x] A5. User menu trigger reads "A admin": avatar initial `aria-hidden`.
- [x] A6. Flash auto-dismiss after 6 s (WCAG 2.2.1): error flashes stay until
      dismissed; info flashes may still auto-dismiss but pause on hover/focus.
- [x] A7. Initial loader overlay: spinner `aria-hidden`, overlay
      `role="status"` with an sr-only "Loading".

### B. Reader (`live/reader_live.ex`, `PageSlider` hook in `app.js`)

- [x] B1. Page slider is 0-based: add `aria-valuetext="Page N of M"`, kept
      in sync by the hook.
- [x] B2. Page turns are silent: polite sr-only live region announcing
      "Page N of M" (two-page spreads: "Pages N–N+1 of M").
- [x] B3. No landmarks/heading: top bar `<header>`/toolbar, page area
      `<main>`, sr-only `h1` with the issue title.
- [x] B4. Button "LTR" → accessible name "Reading direction: left to
      right" (and RTL/vertical equivalents); toggle-like buttons expose state
      (`aria-pressed`) consistently.

### C. Shared components (`core_components.ex`, `ui/forms.ex`, `ui/menu.ex`, `ui/page.ex`, `detail_components.ex`)

- [x] C1. Media card reads its title twice: cover `<img>` gets `alt=""`
      when the title is in the link text.
- [x] C2. Read state hidden from screen readers (`read-mark-stamp` is
      `aria-hidden`): add sr-only "Read" (and in-progress if shown visually).
- [x] C3. `ink_select` `aria-label` hides the current value: use
      `aria-labelledby` = label span + value span so it reads "Sort issues,
      Issue # ascending".
- [x] C4. `field/1`: hint/error linked with `aria-describedby`, error sets
      `aria-invalid`, `required` reaches the control (not only an
      `aria-hidden` asterisk).
- [x] C5. Breadcrumbs: `/` separators `aria-hidden`, last crumb
      `aria-current="page"`; use a list.
- [x] C6. Book page `h1` is only the series name: include the issue number
      ("Paper Moon #3").
- [x] C7. Flash close button label "close" → "Close".

### D. Pages and tokens (`assets/css/tokens.css`, `live/admin_metadata_live.ex`, `live/all_publishers_live.ex`, `live/stats_live.ex`, `live/admin_live.ex`, `live/search_live.ex`, `live/settings_live.ex`, `assets/css/search.css`)

- [x] D1. `--color-faint` (gray-500) is 4.16:1 dark / 4.23:1 light; raise to
      ≥ 4.5:1 in both themes.
- [x] D2. Light-theme `--color-ink` measures ~2.6:1 as text on cream; keep the
      accent for fills, give text uses a darker light-theme value (≥ 4.5:1).
- [x] D3. Admin metadata source forms: 6 inputs without labels
      (`config[username]`, `config[password]`, `config[base_url]`,
      `config[api_key]`); 3 icon-only external links without names.
- [x] D4. Invalid `<dl>` on `/publishers` and `/stats` (non-dt/dd children).
- [x] D5. Admin users table: empty `<th>` gets sr-only "Actions".
- [x] D6. `/search` has no `h1`; year range thumbs are 16 px tall, need a
      ≥ 24 px target.
- [x] D7. `/settings` choice-card previews are `aria-hidden` but contain
      focusable elements: make them `inert`.

## Deferred (needs a design decision)

- Card menu opens only by long press / right click / context-menu key.
  Screen-reader users will not find it. Option: a "More" button on the card
  shown on focus. Ask with ASCII mockups first.

## Verification

- Re-run axe on the same page set (throwaway server, see memory
  `reference_browser_testing`); target zero violations except the deferred one.
- Keyboard pass at 390 px: no invisible focus stops.
- Manual Orca (Linux) pass: home, series, book, reader, a dialog, settings.

## Status (2026-12-26)

All A–D items fixed; `mix test` 843 passed. axe re-run: 0 violations on 20
of 21 pages, except:

- ~~`/settings/security`: 4 inputs without labels~~ fixed 2026-12-26:
  `address_item` labels its control (`for`), hints via `aria-describedby`,
  new-app-password box named, copy buttons say what they copy.
- `/stats`: `scrollable-region-focusable` on `<main>` (charts only, nothing
  focusable). The skip link focuses `#main`, after which arrow keys scroll.
- `/dev/ui` light: `text-ink/80` specimen captions, 3.72:1. Dev-only page.

Follow-ups (done 2026-12-27, ff08075):

- [x] `field/1` wired into login, setup, settings, collections, collection
      picker, bulk select, metadata settings. Not wired: `ink_select`
      controls (no `@rest`, so no `aria-describedby`); fields with no hint or
      error.
- [x] Navbar quick search is an ARIA 1.2 combobox (listbox, options,
      `aria-activedescendant`).
- [x] Card numbers no longer read twice (badge `aria-hidden` when the title
      says it).
- [x] Card menu: "⋯" button on hover/focus by default; UI setting "Card
      actions" → hint mode (sr-only "Press Shift+F10 or the Menu key").
      Shift+F10 / Menu key open it, arrows move, focus returns.
- [x] gettext strings extracted (in the working tree's `priv/gettext`,
      alongside the shares strings).

Done 2026-12-27 (second pass):

- [x] `ink_select` and `date_picker` take global attrs on the trigger
      button, so `field/1`'s `:let` map reaches them. Wired: admin libraries
      Kind (new + per library), metadata overwrite mode, ComicInfo version.
- [x] Quick search Escape: first press closes the list and keeps focus and
      text (the keyup is kept from `phx-keyup`), second clears the text
      (native `type=search`), third leaves the box.

Still open:

- Share dialog expiry `date_picker` (`share_button.ex`) has a hint but does
  not pass `:let={f}` yet.
- Manual Orca pass.
