# Sidecar covers plan — covers in the DB, several per series and book

Goal: close [#63](https://git.aroy-art.com/Aroy/Stashix/issues/63). The
scanner finds every cover image a series folder or book has, stores them in
the database with blurhash, source and file stamp, and pages read covers from
the DB only. A series or book can have **several covers** (`cover.jpg`,
`cover-1.jpg`, `Batman 001-2.jpg`, …): one is the main cover, the others can
be viewed from the cover lightbox, and an admin can pick which is main.

**How to resume:** find the first unticked box, read the phase intro, go. Each
box is sized to be one commit. Tick it in the same commit. Paths are relative
to `stashix_web/`.

Status legend: `[ ]` todo · `[x]` done · `[~]` started, see note · `[-]` dropped, see note

---

## 1. Where we are (2026-11-30)

- **Book covers:** `book_covers` (`lib/stashix/library/book_cover.ex`) holds
  one row per book (`unique_index [:book_id]`): `path`, `blurhash`. `path` is
  always a JPEG in `:thumbnail_dir` named `<book_id>.jpg`.
  `Scanner.generate_thumbnail/3` fills it from, in order: the Calibre
  `cover.jpg`, the first sidecar `<stem>.jpg|jpeg|png|webp`
  (`find_sidecar_image/1`, exact-case extensions only), else the file's first
  page (`Thumbnail.generate/2`). The sidecar is *copied* over the extracted
  cover; nothing records where it came from.
- **Series covers:** no row. `Library.series_folder_cover/2`
  (`lib/stashix/library.ex:1363`) runs up to 4 `File.exists?` plus a
  `sees_whole_series?` query on every call: `get_series_cover/2` (the
  `/api/series/:id/cover` route) and both mounts of `SeriesLive`
  (`series_live.ex:37`, `:463`).
- **Blurhash:** `SeriesLive` derives the folder cover's blurhash at mount with
  `ImageResizer.blurhash/1` (stopgap `1620dbf`). List pages
  (`attach_series_blurhashes/2`, `series_cover_blurhash_map/2`) use the first
  issue's blurhash even when the card shows the folder cover.
- **Resize cache:** `ImageResizer` keys on `md5(source_path)` only. Replacing
  `cover.jpg` keeps serving old thumbnails and the old blurhash. Book covers
  dodge this because `generate_thumbnail/3` calls `bust_cache/1`. Responses
  carry `cache-control: public, max-age=86400` with no version in the URL, so
  browsers hold the old image for a day too.
- **FileWatcher:** image extensions are already sidecar extensions
  (`@sidecar_exts`); an image change rescans the book whose stem matches
  exactly (`find_comic_for_stem/1`). A `cover.*` change in a series folder
  matches no book and is dropped.
- **UI:** `hero_cover` (`components/detail_components.ex:26`) shows one cover
  and opens a single-image `lightbox`. Book and series pages both use it.
- `BookCover` is joined in ~30 places (`library.ex`, `health.ex`,
  `calibre/sync.ex`, Kobo, OPDS) on the assumption of one row per book.

## 2. Decisions

- [x] **S1 — Main cover: base file wins, admin can pin** (settled 2026-11-30).
  The unnumbered file (`cover.jpg`, `<stem>.jpg`) is main; with none, the
  lowest variant number. An admin can pin another variant; the pin lives in
  the DB and survives rescans while that file exists. Pin removed or file
  gone → back to the rule.
- [x] **S2 — Variants shown in the lightbox only** (settled 2026-11-30). No
  thumbnail strip. The hero cover gets a small `1/4` badge when there is more
  than one; the lightbox swipes / arrow-keys between them and says
  "Cover 2 of 4".
- [x] **S3 — Two tables, one module.** (settled 2026-12-02) Keep `book_covers` (too many joins to
  move) and add `series_covers` with the same columns. Shared code (variant
  matching, stamping, blurhash, main-pick) lives in a new `Stashix.Covers`.
  A single polymorphic `covers` table was the issue's alternative; rejected
  because every existing `BookCover` join would change anyway and two FKs
  with a check constraint buy nothing here.
- [x] **S4 — Variant file names.** (settled 2026-12-02) A variant is the base stem plus a
  separator and a number, any image extension, case-insensitive
  (`.jpg .jpeg .png .webp .avif .gif`; see S9):
  - separators: `-N`, `_N`, ` (N)`, `.N` → `cover-1.jpg`, `cover_2.png`,
    `cover (3).webp`, `Batman 001.4.jpg`.
  - no plain-space separator (`Batman 001 2.jpg`): book stems already end in
    numbers, so it is ambiguous.
  - **exact stem wins:** if `Batman 001-1.cbz` exists, `Batman 001-1.jpg` is
    that book's base cover, not variant 1 of `Batman 001`.
  - `N` sorts numerically (`-2` before `-10`); ties across separators sort by
    file name.
  - Series folders: base stems `cover`, `folder`, `poster` (Kodi/Plex
    names), each with variants. More than one stem present → `cover` beats
    `folder` beats `poster` for main; all are listed (S10).
- [x] **S5 — Embedded cover stays a variant.** (settled 2026-12-02) The first-page / embedded
  thumbnail is stored as its own row with `source: embedded`. It is main only
  when the book has no sidecar (or it is pinned), and lists last in the
  lightbox. Calibre's `cover.jpg` is `source: calibre` and ranks like a base
  sidecar.
- [x] **S6 — Sidecars are served from the library, not copied.** (settled 2026-12-02) A sidecar
  row's `path` is the file in the library. Only `embedded` covers live in
  `:thumbnail_dir`. Saves the copy and makes `mtime`/`size` meaningful.
  Cost: a missing / unmounted library shows no cover until rescan — same as
  reading, so acceptable.
- [x] **S7 — Cache keyed on the file stamp.** (settled 2026-12-02) Resize-cache key becomes
  `md5(path <> mtime <> size)`; cover URLs gain `?v=<stamp>` so the
  one-day browser cache can't serve a replaced image. On a stamp change the
  scanner busts the old key's files.
- [x] **S8 — Rating rule unchanged.** (settled 2026-12-02) A folder cover is unrated: shown only
  to users who may see every book in the series; others get the main cover
  of the first issue they can see. Checked with one batched query per list
  page, not per card.
- [x] **S9 — AVIF and GIF sidecars read** (settled 2026-12-02). libvips
  reads both (checked on the dev host: GIF built in, AVIF via libheif as a
  dynamic module). On Alpine the heif loader is the separate `vips-heif`
  package, so the runtime image needs it. A GIF uses its first frame;
  resized output stays JPEG/WebP as today.
- [x] **S10 — Kodi/Plex folder names** (settled 2026-12-02). `folder.*` and
  `poster.*` count as series covers alongside `cover.*` (S4).
- [x] **S11 — Kobo and OPDS get the main cover only** (settled 2026-12-02).
  Their cover URLs point at the main cover; variants are a web UI / API
  feature.

## 3. Schema

```
book_covers (existing, changed)
  id, book_id, path, blurhash, timestamps         -- existing
  source    text not null default 'embedded'      -- embedded | sidecar | calibre
  variant   int  not null default 0               -- 0 = base file, N = -N suffix
  mtime     utc_datetime                          -- of `path`; embedded: of the book file
  size      bigint
  main      bool not null default false
  pinned    bool not null default false
  - drop unique_index [:book_id]
  + unique_index [:book_id, :path]
  + unique_index [:book_id] where main          (one main per book)
  + unique_index [:book_id] where pinned

series_covers (new) — same columns, series_id instead of book_id,
  source is always 'folder'.
```

`Book has_one :cover` becomes `has_one :cover, BookCover, where: [main: true]`
and `has_many :covers` is added; `Series` gets both too. Every raw
`join c in BookCover` adds `and c.main`.

## 4. Phases

### Phase 1 — Book covers in the DB, several per book

Data and scanner only; the UI still shows the main cover.

- [x] Migration: new `book_covers` columns and indexes (§3). Backfill:
  existing rows → `main: true`, `source: 'embedded'` (we can't tell; the next
  scan corrects sidecar rows). `BookCover` schema + changeset;
  `Book.has_one :cover` with `where: [main: true]`, `has_many :covers`.
  Also widened `path` to `text` (library paths outgrow varchar(255)).
- [x] Audit every `BookCover` join (`library.ex`, `health.ex`,
  `calibre/sync.ex`, `kobo_controller.ex`, OPDS feed) to filter `main`.
  Delete paths (`library.ex:3233…3346`) delete every row and only remove
  files under `:thumbnail_dir`, never library sidecars. Test: a book with
  three covers appears once in every list.
- [x] `Stashix.Covers.find_book_sidecars(file_path)`: one `File.ls` of the
  folder, match S4 rules (case-insensitive, exact-stem-wins against the
  folder's book files), return `[%{path, variant, mtime, size}]` sorted.
  Replaces `Scanner.find_sidecar_image/1`; `calibre_folder_cover/1` moves in.
  Unit tests for every separator, `-2` vs `-10`, `.JPG`, the exact-stem
  collision.
- [x] `Covers.sync_book_covers(book, file_path, calibre_image)`: upsert one
  row per found file, compute blurhash only for new or changed stamps, delete
  rows whose file is gone (busting their cache), keep the embedded row, then
  `pick_main/1` (pinned → base sidecar/calibre → lowest variant → embedded).
  `Scanner.generate_thumbnail/3` calls it; the embedded thumbnail is only
  extracted when there's no embedded row yet or the book file's hash changed.
  Still broadcasts `{:cover_updated, book_id}`.
  *Note:* the embedded row's `mtime`/`size` hold the **book file's** stamp
  (not null as §3 first said), which is how "book changed" is detected.
  Blurhash reads the image as bytes: libvips caches opens by file name, so
  a replaced file opened by path decodes as the old image.
- [x] AVIF / GIF (S9): add `vips-heif` to the runtime stage of
  `Dockerfile`; test that a `.avif` and an animated `.gif` sidecar each
  give a cover and a blurhash (first frame for GIF).
- [x] `ImageResizer`: stamp-aware cache key (S7); `bust_cache/2` takes the
  old stamp. `CoverHelper.serve_cover` unchanged apart from the key.
  (Checked: `Image.thumbnail/2` from a path is not hit by the libvips open
  cache, so resizing a replaced file is fresh; only `Image.open/1` is.)
- [x] FileWatcher: `find_comic_for_stem/1` strips a variant suffix before
  matching, so `Batman 001-2.jpg` rescans `Batman 001.cbz`. Delete events
  count. Test with a temp folder.

### Phase 2 — Series folder covers in the DB

- [x] Migration + schema: `series_covers` (§3); `Series has_one :cover`
  (main), `has_many :covers`.
- [x] `Covers.sync_series_covers(series)`: scan `series.path` for
  `cover*` / `folder*` / `poster*` per S4 and S10, same upsert / blurhash / delete / pick-main as books. Called from
  the scanner once per series folder per scan (not per book), and for new
  series.
  *Note:* changes broadcast `{:series_cover_updated, id}` on their own
  topic (`Covers.series_cover_topic/1`), not `scan:` — every LiveView
  listens there without a catch-all. A folder with a `metadata.opf` has no
  series covers. Variants of different names rank by name first
  (`cover-2` beats `folder-1`).
- [x] FileWatcher: an image whose stem is `cover`, `folder` or `poster`
  (or a variant of one), in a folder that is a known `series.path`, debounces a
  `{:trigger_series_covers, series_id}` instead of a book scan. Calibre book
  folders' `cover.jpg` still goes to the book (metadata.opf next to it).
- [x] `Library.series_folder_cover/2` and `get_series_cover/2` read
  `series_covers` (main) — no `File.exists?`. Keep `sees_whole_series?` (S8).
- [x] `attach_series_blurhashes/2` / `series_cover_blurhash_map/2`: one query
  for series with a main folder cover, one batched "series with a book this
  user can't see" query for restricted users, then the first-issue fallback
  for the rest. Card blurhash now matches the card image. Test both access
  modes.
- [x] `SeriesLive`: read cover path + blurhash from the DB; drop
  `ImageResizer.blurhash/1` and its call sites (issue's last bullet). Mount
  does zero disk checks.

### Phase 3 — Variants in the UI and API

- [x] Routes: `GET /api/books/:id/covers` and `GET /api/series/:id/covers`
  list `{id, source, variant, main, pinned, blurhash, url}` (series list
  respects S8). `GET …/covers/:cover_id` serves one with the usual `s=`/`w=`
  params. OpenApiSpex schemas. Existing `…/cover` stays = main.
  *Done: one `CoverController`; lists are JSON (`:api` + `:auth`), images
  are media routes (session). Order: main first, then by main rank, embedded
  last (`Covers.in_order/1`). A user who may not see the whole series gets
  an empty series list. `url` already carries `?v=` (`Covers.version/1`).*
- [x] Cover URLs carry `?v=<stamp>` (S7) everywhere they are built (book
  and series cards, hero, OPDS, Kobo thumbnail). OPDS and Kobo keep serving
  the main cover only (S11); a test checks a pinned variant reaches them.
  *Done: `StashixWeb.CoverUrl` builds them; `Covers.version/1` hashes path +
  mtime + size, and falls back to the blurhash for unstamped rows and for
  series cards (they only carry the blurhash of the image the user gets, so
  no extra query). A `v=` URL is served `immutable` for a year, else a day as
  before. Not versioned: Kobo — its thumbnail URL is a template
  (`{ImageId}/thumbnail/…`) with no room for a query, and the route resizes
  on the fly (`w=`) without a cache header, so only the device's own cache
  can be stale. Also left bare: small spots that only have ids (series
  stacks, collection mosaics, page backdrops, admin lists); they keep the
  one-day cache.*
- [x] `hero_cover` / `lightbox`: accept a list of covers. Badge `1/N` on the
  hero when N > 1; lightbox gets prev/next buttons, arrow keys and swipe,
  caption "Cover 2 of 4" (+ "From file" for embedded). Built from ink
  components (`/dev/ui`), add a `/dev/ui` example. Main cover opens first.
  *Done: `lightbox` takes `:slide` entries (src, caption, an inner block
  beside the caption for box 4's menu); one picture still works with `src`.
  The hook hides all but the shown slide, swipes only when not zoomed, and
  goes back to the first on close. `hero_cover covers=` comes from
  `DetailComponents.cover_slides/2`, empty for a single cover. The series
  hero lists folder covers only; when it shows the first issue's cover
  instead (no folder cover, or S8) it stays a single picture. Badge is a
  static `pill`. Checked in a browser: buttons, arrows, swipe, reopen.*
- [x] Admin pin: in the lightbox's ⋯ menu, "Use as main cover" on a
  non-main variant and "Reset main cover" when pinned. `Covers.pin/2`,
  `Covers.unpin/1`; broadcasts `{:cover_updated, …}` so open pages swap.
  `PUT /api/{books,series}/:id/covers/:cover_id/pin` + `DELETE …/pin`,
  admin only. Tests: pin survives a rescan; deleting the pinned file falls
  back to the rule.
  *Done: `Covers.pin/1` (the cover knows its owner) and `unpin/1`; series
  broadcast on their own topic as in Phase 2. Menu is
  `DetailComponents.cover_menu/1`; the events are in both pages'
  admin-only lists. Slides are keyed by cover id, so the open lightbox stays
  on the picture just pinned while it moves to the front. Both API calls
  answer with the new covers list. Checked in a browser.*
- [x] Book edit component's cover section (if any) and the docs site
  (`../Stashix-Site`): document the naming rules from S4.
  *Done: the edit component has no cover section. Docs site commit 73c3f60:
  a "Cover images" section in the scanner's file-structure page (names,
  extensions, separators, main cover, pinning, when changes show up) and
  the thumbnails step of "How the scanner works" brought up to date.*

### Phase 4 — Cleanup

- [x] Remove the copy-over-thumbnail leftovers: orphaned `<book_id>.jpg`
  files for books whose main cover is now a sidecar (one-off task in the
  health checks, `health.ex`).
  *Done: `<book_id>.jpg` is still the embedded cover's file (S5 keeps that
  row next to the sidecars), so it isn't an orphan. What is: any file in
  `:thumbnail_dir` no embedded row points at (old copies under another
  name, deleted books, covers dropped by hand). `Health.unused_thumbnails/0`
  lists them, skipping files younger than ten minutes in case a scan is
  mid-save; `remove_unused_thumbnails/0` deletes them and their resized
  copies. Admin → Cleanup shows the count and size with a confirmed
  Remove button. Run by hand, not on a schedule.*
- [x] Close #63 with a link to this plan. *Closed 2026-12-02.*

## 5. Open questions

None. (Kobo/OPDS variants, Kodi/Plex names and AVIF/GIF settled as
S9–S11 on 2026-12-02.)
