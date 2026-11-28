# Changelog

All notable changes to Stashix are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). Before 1.0.0 the database schema and
API can change between any two releases; back up the database before
upgrading.

## [Unreleased]

## [0.1.0] - 2026-11-28

Books support, Calibre libraries, reader sync and collections.

- Ebook libraries alongside comics: a text reader for EPUB, PDF, MOBI, AZW3
  and FB2, with highlights, notes, bookmarks and read aloud.
- Calibre libraries read straight from Calibre's database, kept in sync.
- OPDS 1.2 and 2.0 catalogs, and reading progress sync with OPDS apps,
  KOReader and Kobo e-readers.
- Collections of books and series, ordered and shareable, with Kobo shelves.
- Human-readable URLs, a data saver option, and a translatable interface.

This release adds 18 database migrations. Back up the database before
upgrading.

### Added

- Comics and books library kinds, with a kind switcher in the sidebar and mobile drawer, kind marks on the All view, and books libraries labelled as books
  ([`f603862`](https://github.com/aroy-art/stashix/commit/f6038627806c5a8ce30a8c959c057118bd495fa5), [`7f5ffd5`](https://github.com/aroy-art/stashix/commit/7f5ffd5b0573694a76a3f63257bceb113b993383), [`bf92baa`](https://github.com/aroy-art/stashix/commit/bf92baaab1b9fce57d9f5e65afe9c93244b240c2), [`f136cd0`](https://github.com/aroy-art/stashix/commit/f136cd0fafa5030cc4a604d5da8eeb3319ba86ad), [`0c85758`](https://github.com/aroy-art/stashix/commit/0c85758ed95e28cd39c2d6c0e912cc711f026937)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Content kind per file, with a per-book override, and text PDF detection
  ([`cacd8eb`](https://github.com/aroy-art/stashix/commit/cacd8eb1b6b85fa66d7f2792ceb685dd35d5d7e4), [`eb7d5e3`](https://github.com/aroy-art/stashix/commit/eb7d5e3ad14716e416ae1620744c0e1b39296b08)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Text reader for EPUB and PDF, streamed with byte ranges and one EPUB entry at a time
  ([`88c4f28`](https://github.com/aroy-art/stashix/commit/88c4f284a375a87b8f6439463220cb63e40ff325), [`8f4e826`](https://github.com/aroy-art/stashix/commit/8f4e826bc61aeb9a48b815b5ddd6b4a592fa9ef0), [`2e3bc58`](https://github.com/aroy-art/stashix/commit/2e3bc588a9f4ccc464afe80f94603a084e80ad09), [`04ab6e4`](https://github.com/aroy-art/stashix/commit/04ab6e46a06a49e0e2c99957fedfb10679a66a34), [`f44c9b4`](https://github.com/aroy-art/stashix/commit/f44c9b443b0d69b60c3926a442c21055b771936b)) by [@Aroy-Art](https://github.com/Aroy-Art)
- MOBI, AZW3 and FB2 books
  ([`2dfd354`](https://github.com/aroy-art/stashix/commit/2dfd354c6dd406d6d48011ad111bde18d02146b0)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Reading progress as locators and progression
  ([`c5e17b0`](https://github.com/aroy-art/stashix/commit/c5e17b0e02a45a3f527a312c17b62c354291b827)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Highlights, notes and bookmarks in the text reader, region highlights in the comic reader, and highlights on the book page
  ([`cd6fca4`](https://github.com/aroy-art/stashix/commit/cd6fca4504be4361dd035653bf0f973807576e32), [`805aa83`](https://github.com/aroy-art/stashix/commit/805aa837fd3ff647cc8a6ada1c4c482c220ef294)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Read aloud in the text reader
  ([`5fb7355`](https://github.com/aroy-art/stashix/commit/5fb73558b47eeab3114e8cb77b7a0574a29cbb23)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Text reader extras: ctrl + wheel zoom, working links confirmed before leaving the book, a cover page, fitted picture pages, FB2 load progress, a spinner on PDF pages still loading, and a format switcher in the View menu
  ([`09a1f43`](https://github.com/aroy-art/stashix/commit/09a1f430c72283f21364b366493f023887ae53ad), [`c78a554`](https://github.com/aroy-art/stashix/commit/c78a554ff9da6d49f3870aa13dac7ebfc232417c), [`5fea878`](https://github.com/aroy-art/stashix/commit/5fea87865bb2f31cc8f0fb7bbf1298ed1cee73d2), [`3cf7e2b`](https://github.com/aroy-art/stashix/commit/3cf7e2b151711dbaa6c7686c9f904e01888656c8), [`78a02a7`](https://github.com/aroy-art/stashix/commit/78a02a74be0112d54dc04784a55760679f340997)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Calibre libraries: read from a checked snapshot of Calibre's database, books, files and covers synced on database changes (with a stamp poll as fallback), added from setup and admin with sync status, and kept out of scans, write-back and matching
  ([`ec748a3`](https://github.com/aroy-art/stashix/commit/ec748a3e83eeef422a561e50bfe991f0bbd47448), [`2370895`](https://github.com/aroy-art/stashix/commit/2370895909ccd9aad555c280d3f49982994155ca), [`2b5ae22`](https://github.com/aroy-art/stashix/commit/2b5ae220ce1baf835964f58e15cca3f963c8d7a7), [`1b3b539`](https://github.com/aroy-art/stashix/commit/1b3b5397027ade90ffebb1ef15c250b28c2ad7f8), [`4faecf3`](https://github.com/aroy-art/stashix/commit/4faecf3dca709e969f6cbfb43727cda225d2904e), [`b77403e`](https://github.com/aroy-art/stashix/commit/b77403eb4b68fb11626814b14d9c9411c5de7948), [`973a6a1`](https://github.com/aroy-art/stashix/commit/973a6a1f411a6a682556d447127644e450be49e5), [`76d60a8`](https://github.com/aroy-art/stashix/commit/76d60a884ad9f9184dd60f01c31b85e57cb71ea2)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Calibre fields read-only in the edit dialogs, custom columns on the book page and in search, read status from a Calibre column, author and series notes and links, and reading position from Calibre's viewer
  ([`b89e6f0`](https://github.com/aroy-art/stashix/commit/b89e6f0880c7ac448ed71b643848cf406d4a4af1), [`96907bb`](https://github.com/aroy-art/stashix/commit/96907bb2dc38980186633843dbe91c5b356ee867), [`85e51a6`](https://github.com/aroy-art/stashix/commit/85e51a66c2ab111909810f7a3a688033a692c201), [`5fd8429`](https://github.com/aroy-art/stashix/commit/5fd84291362440ca97440f24bca9efbded6a568c), [`6baac79`](https://github.com/aroy-art/stashix/commit/6baac79db4288cbaa8d20f1d252d27f0a4a16801)) by [@Aroy-Art](https://github.com/Aroy-Art)
- OPF metadata from package files, sidecars and inside EPUBs; Calibre book folders keep their own series
  ([`6a5519e`](https://github.com/aroy-art/stashix/commit/6a5519e6314ce33175a2a01919a75493be53c3c5), [`a8a2765`](https://github.com/aroy-art/stashix/commit/a8a2765c2ecdc756e62013ff95423de6b79f801f), [`f6126e3`](https://github.com/aroy-art/stashix/commit/f6126e3fd9c3ad7907ecd9aaa65f52ed4c43d7b7)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Rating, added date and book id links on the book page
  ([`890d2eb`](https://github.com/aroy-art/stashix/commit/890d2ebf6c0624bc992752c7b12c1280c53174b4)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Sort books by sort title, author and Calibre's added date, and filter by file format with extended book info
  ([`04c5ebc`](https://github.com/aroy-art/stashix/commit/04c5ebcee56465954ad8b2a183193d710870bcab), [`467ccac`](https://github.com/aroy-art/stashix/commit/467ccace3dc3684f7c68db8d59607f58ed90ce23)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Search inside EPUB and PDF books, by ISBN and other book ids, with word-prefix and fuzzy title matching
  ([`5549099`](https://github.com/aroy-art/stashix/commit/5549099a12fa1f3618985c7fb7a8fa45bc298de5), [`48bfc38`](https://github.com/aroy-art/stashix/commit/48bfc38fe1ddbe38f885fcdc024df16d84bc33d4), [`6928d41`](https://github.com/aroy-art/stashix/commit/6928d41f0025276f6128747250214dfabb1ef25f)) by [@Aroy-Art](https://github.com/Aroy-Art)
- OPDS 1.2 catalog with page streaming and app passwords
  ([`d218dd2`](https://github.com/aroy-art/stashix/commit/d218dd207be1d4f4d72921b4bbf0f183d0bbc9d1)) by [@Aroy-Art](https://github.com/Aroy-Art)
- OPDS 2.0 catalog with reading progress sync, Calibre uuids as entry ids, best format first
  ([`e2a9a00`](https://github.com/aroy-art/stashix/commit/e2a9a002ed83aec32087d89c4ce431b174b6e0fe), [`b6320a4`](https://github.com/aroy-art/stashix/commit/b6320a40dc7a18f5af2da01f25796e82f59d0a7b)) by [@Aroy-Art](https://github.com/Aroy-Art)
- KOReader progress sync server
  ([`726ae0e`](https://github.com/aroy-art/stashix/commit/726ae0e9ffd16d5f0810f9b4b2ba4c19e89f770d)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Kobo sync, passing store calls on to Kobo
  ([`e380f64`](https://github.com/aroy-art/stashix/commit/e380f640d9a79b1d7b03672b7eec548eb9199419), [`eef0a89`](https://github.com/aroy-art/stashix/commit/eef0a89e8de671da0d29fc3860bc45b93b2aee8e)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Collections of books and series: their own pages, add from book and series pages, drag to reorder, pick a cover, a home page shelf, an optional sidebar list, and found from the search page
  ([`6888d7a`](https://github.com/aroy-art/stashix/commit/6888d7a7a1643ac263fe39214b1cc5422f5bb090), [`f49b61f`](https://github.com/aroy-art/stashix/commit/f49b61f458eee05c9323d36377fc3cc6034a9319), [`004c8d1`](https://github.com/aroy-art/stashix/commit/004c8d199789548359be1695795c5563087c9604), [`f53f0e7`](https://github.com/aroy-art/stashix/commit/f53f0e7a4e64d4fd6fe753643262a3b09a3830b3), [`b5d39b5`](https://github.com/aroy-art/stashix/commit/b5d39b5efacd13ceaa1c8f398227c7640e0b2bde), [`8b14188`](https://github.com/aroy-art/stashix/commit/8b14188507b594dca21e5e4124c3142ec2c87bc7), [`b3fbb09`](https://github.com/aroy-art/stashix/commit/b3fbb0970ed065390e88fc56f9acf7911e6c38ac), [`aeaf9d3`](https://github.com/aroy-art/stashix/commit/aeaf9d359922dd4da6e5668f47152720be8de079)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Collections in the OPDS catalogs, as Kobo shelves both ways, and in a REST API
  ([`5e869c9`](https://github.com/aroy-art/stashix/commit/5e869c9ea0e42fdf2b66a937afd57ecab25fa921), [`9ab8f7d`](https://github.com/aroy-art/stashix/commit/9ab8f7de012a797f9a693a53c734e90ca531a53b), [`3ae0832`](https://github.com/aroy-art/stashix/commit/3ae0832c1474e3ff37308b13de4af9d1104bef1f)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Pick several cards to add them to a collection, with a card menu on long press; read marks follow at once; the toolbar Select buttons are gone
  ([`fbfb880`](https://github.com/aroy-art/stashix/commit/fbfb880de0c45e3cad1574bd121d53433a05ce35), [`722a85a`](https://github.com/aroy-art/stashix/commit/722a85aae5bed169c395f9cb82a467e627ecb397), [`0d2e9e4`](https://github.com/aroy-art/stashix/commit/0d2e9e485977907ecd372924f9ed78534d66c698), [`5944caa`](https://github.com/aroy-art/stashix/commit/5944caa2c604d2e709933322b9f2d4b3a91ae2e2)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Download issues, whole series and collections (as a ZIP), with a per-library download permission
  ([`38db5bc`](https://github.com/aroy-art/stashix/commit/38db5bc56f8b769f0660fa920c72a90c42af918b), [`394cbec`](https://github.com/aroy-art/stashix/commit/394cbec3a385d740b7e6f16e06b30b452ae40efd), [`68ca48a`](https://github.com/aroy-art/stashix/commit/68ca48acef908f89787f76fce6c82311e796906c)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Human-readable slugs in detail page URLs, linked across the app
  ([`faa7698`](https://github.com/aroy-art/stashix/commit/faa769813408666b715345a47594d9859ab8bfed), [`9abd73f`](https://github.com/aroy-art/stashix/commit/9abd73f7e6ff87218267ecd30b77a759134925a8)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Data saver option, which also skips the series cover fans
  ([`03ff301`](https://github.com/aroy-art/stashix/commit/03ff301a7a4693e79968494ab7826cc5545bdc2e), [`9a9a98c`](https://github.com/aroy-art/stashix/commit/9a9a98c39a22251b2ce46ff7fe929aeee110b15f)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Translatable interface, with the language picked per request and dates and numbers in the user's locale
  ([`fda4a00`](https://github.com/aroy-art/stashix/commit/fda4a002da496c8a391942688939fce77b9fc9e2), [`18235a6`](https://github.com/aroy-art/stashix/commit/18235a6146f3d064de0abc1ffcae944049cb869a), [`0996c6f`](https://github.com/aroy-art/stashix/commit/0996c6fce63ec7a0957306a30d32e7870a089438), [`2840a7d`](https://github.com/aroy-art/stashix/commit/2840a7d8d99f0d4ee09f3e2ca1208f3652dc7550), [`761aabd`](https://github.com/aroy-art/stashix/commit/761aabdbd5325a02c93a14240341748414eb0c5a), [`d3ae5d2`](https://github.com/aroy-art/stashix/commit/d3ae5d2a802ed8fc039c7598ffc2f4ace18c7005), [`4dc8180`](https://github.com/aroy-art/stashix/commit/4dc81807f207747055deea7489aca02ff563f79b), [`1eed932`](https://github.com/aroy-art/stashix/commit/1eed932bc86059709668647cb4fa7fe7cffed79d)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Hide empty libraries from the home page, shorter library cards in the side column
  ([`641ff85`](https://github.com/aroy-art/stashix/commit/641ff850265a32a83f9c6d71ca8e0c644a616792), [`6a1d0f0`](https://github.com/aroy-art/stashix/commit/6a1d0f07afe486d6eebf48929450a1fbcae90941)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Collapse long series and issue summaries
  ([`fabb562`](https://github.com/aroy-art/stashix/commit/fabb56253f3038aa00886042ff6b25a0819cb9a0)) by [@Aroy-Art](https://github.com/Aroy-Art)

### Changed

- Cache page lists per book file
  ([`caab89e`](https://github.com/aroy-art/stashix/commit/caab89e8c4317afaf8e48072e2d281ea9db4d920)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Render PDF pages straight to stdout
  ([`eb5f726`](https://github.com/aroy-art/stashix/commit/eb5f7260d7008d6a33fa13ba5d14ef682cda9223)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Render PDF pages at the width the screen needs
  ([`cb70233`](https://github.com/aroy-art/stashix/commit/cb702339c604fd5b9e3e8fe46f9f7cb657e79c0d)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Make covers as books import, skip clearing new books
  ([`b7d6dd1`](https://github.com/aroy-art/stashix/commit/b7d6dd1461db0049e59ec440234035d7c0ebc5c1)) by [@Aroy-Art](https://github.com/Aroy-Art)

### Fixed

- Settle short-id collisions by slug
  ([`a6a4763`](https://github.com/aroy-art/stashix/commit/a6a4763ab6e9619e9e72a6090702c69870588d18)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Return to WebSocket after LongPoll fallback
  ([`59172d2`](https://github.com/aroy-art/stashix/commit/59172d28726d0bd72c795d810f9027c7db3e8adf)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Use renamed lucide triangle icon
  ([`331fd68`](https://github.com/aroy-art/stashix/commit/331fd68f3a5095d3c88fef92965f2dc9a8b85df3)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Standalone books show title in breadcrumbs
  ([`ad6ec12`](https://github.com/aroy-art/stashix/commit/ad6ec1236719ead7f54c241b546a36dbab85a12d)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Fit image pages to the screen on every page
  ([`debf4d6`](https://github.com/aroy-art/stashix/commit/debf4d639daa22f4359c9c7ee35e405c2b93e16c)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Unstick the scan queue, let admins drop queued scans
  ([`aa6f718`](https://github.com/aroy-art/stashix/commit/aa6f7185ceee4756f59c13b5186652ca274859a7)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Theme the EPUB page background from first paint
  ([`79cad70`](https://github.com/aroy-art/stashix/commit/79cad70d1bceb2160a8bbe8faaa4d5322fe0c462)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Turn EPUB pages on taps in the margins
  ([`8bcdd59`](https://github.com/aroy-art/stashix/commit/8bcdd59210228eb59cc57756f1e6f926f074c35f)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Keep the text reader's side panel clear of the bars
  ([`344ad05`](https://github.com/aroy-art/stashix/commit/344ad0595c468eb6631e64c533adbdf5d777aa39)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Create authors and publishers before importing books in parallel
  ([`7a6a2b5`](https://github.com/aroy-art/stashix/commit/7a6a2b50372c8ea07256c8c26acfbc677b751d1f)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Open a multi-format book in its best format
  ([`9527e09`](https://github.com/aroy-art/stashix/commit/9527e0903a2dd785500b305ac28b6a6a209efae5)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Stop long publisher names clipping on the card
  ([`667a587`](https://github.com/aroy-art/stashix/commit/667a5878ca480e233466b9efa82c77dd2ce3e628)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Stretch the cover strip to the card's full height
  ([`8a837f7`](https://github.com/aroy-art/stashix/commit/8a837f73f5b9cc63f923d67db257a73a2778e66d)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Put a lone last library card in the right-hand slot
  ([`89d4979`](https://github.com/aroy-art/stashix/commit/89d497909dde0f189c3a75e1b2db05ae008a0413)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Wrap series status pills instead of clipping
  ([`9b3026c`](https://github.com/aroy-art/stashix/commit/9b3026cdf7640a50db54ff6843d078087def315c)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Open Kindle books faster, save progress on close
  ([`a0ada5d`](https://github.com/aroy-art/stashix/commit/a0ada5d03f6a3e12984b7ffe80bffed02fac6dd7)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Make cleanup and health pages usable on mobile
  ([`81581e7`](https://github.com/aroy-art/stashix/commit/81581e7de7b201791dcdeb05442ba5d44aeb4c9b)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Drop square-bracket tags from filenames, keep bracketed years
  ([`67d4309`](https://github.com/aroy-art/stashix/commit/67d4309ea477d1ca4b17604fa4ad0cab644e73e1)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Stop big ZIP downloads timing out
  ([`bd9289b`](https://github.com/aroy-art/stashix/commit/bd9289b0d8495741e6fe70b15870a970fe39fe20)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Open EPUBs at progress saved by other apps
  ([`50ac074`](https://github.com/aroy-art/stashix/commit/50ac074bb1d86d4dcc869ca0fe2acefaaba939a1)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Cards' tick boxes are the theme's checkbox
  ([`53e5f44`](https://github.com/aroy-art/stashix/commit/53e5f446df431ec0aa2282851296c73efbd6054c)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Use the pdf.js legacy build so older Safari opens PDFs
  ([`268b51f`](https://github.com/aroy-art/stashix/commit/268b51f1b32a3b56282344822a86d24e8227457c)) by [@Aroy-Art](https://github.com/Aroy-Art)

### Known issues

- The metrics listener (port 9568) has no authentication. `docker-compose.yml`
  does not publish it; if you publish it, bind it to localhost or a private
  interface.
- `X-Forwarded-For` is trusted from any client, so the IP shown in the
  sessions list can be spoofed.
- Library files with many made-up XML element names can, over many scans,
  exhaust the atom table and crash the server.

## [0.0.2] - 2026-11-11

Bug fixes, and metadata sidecars named after their format.

Metadata sidecars are now written as `<file>.MetronInfo.xml` and
`<file>.ComicInfo.xml`. An existing `<file>.xml` sidecar is still read, and is
replaced by the new files the next time Stashix writes that book's metadata.

### Added

- Disable match buttons when no source is ready ([`f6d6ebe`](https://github.com/aroy-art/stashix/commit/f6d6ebea7357b0bfb543eca1a170a939a32841d1)) by [@Aroy-Art](https://github.com/Aroy-Art)

### Fixed

- Centre the mobile page window on the current page ([`c98a859`](https://github.com/aroy-art/stashix/commit/c98a85927f32f74a4574055fb562aed33ea63e99)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Allow loopback origins for the LiveView socket ([`04f0fda`](https://github.com/aroy-art/stashix/commit/04f0fdaec0e1b3c4a2fdbf13ccc24128d12bac7d)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Install inotify-tools in the runtime image ([`1d6dbff`](https://github.com/aroy-art/stashix/commit/1d6dbff40c1a034cac8c05cc632f6bd1d44079b7)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Keep running when the file watcher can't start ([`79b6cb3`](https://github.com/aroy-art/stashix/commit/79b6cb30923e6a37410aa3aac346495e1b09f266)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Stop the initial-load cover from blocking clicks ([`684525f`](https://github.com/aroy-art/stashix/commit/684525fd2f14f737f313c3fb948570ea267566d1)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Keep credits that come without a role ([`7a76339`](https://github.com/aroy-art/stashix/commit/7a763398b90086298c2cd1b66fc21b37249eb892)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Serve digested favicon and manifest in prod ([`1311adb`](https://github.com/aroy-art/stashix/commit/1311adbeaf59f7cfd1f84911a3db308b0305598a)) by [@Aroy-Art](https://github.com/Aroy-Art)
- One access line per request ([`c002741`](https://github.com/aroy-art/stashix/commit/c0027412ad3eaeee78e4b432f273eb5452bcf201)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Add lksctp-tools to silence the libsctp warning ([`0003573`](https://github.com/aroy-art/stashix/commit/0003573ca6e84fcf8d06a5707dc00ec90bc9aea3)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Show blurhash behind series start-reading picks ([`97e400d`](https://github.com/aroy-art/stashix/commit/97e400d53d408152684a893a7bff1d096768c9f0)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Blurhash placeholder for folder cover images ([`1620dbf`](https://github.com/aroy-art/stashix/commit/1620dbf566f03a7320443357659364357816820a)) by [@Aroy-Art](https://github.com/Aroy-Art)
- Name sidecars after their format ([`ecf73b1`](https://github.com/aroy-art/stashix/commit/ecf73b182a2d396dce71cf42914d0b2576c7df77)) by [@Aroy-Art](https://github.com/Aroy-Art)

### Known issues

- The metrics listener (port 9568) has no authentication. `docker-compose.yml`
  does not publish it; if you publish it, bind it to localhost or a private
  interface.
- `X-Forwarded-For` is trusted from any client, so the IP shown in the
  sessions list can be spoofed.
- Library files with many made-up XML element names can, over many scans,
  exhaust the atom table and crash the server.

## [0.0.1] - 2026-11-10

First public release.

### Added

- Self-hosted library server for comics and ebooks, with multiple libraries
  and folder watching.
- In-browser readers for CBZ, CBR, CB7, EPUB and PDF, with a webtoon
  (long-strip) mode. EPUB and PDF pages are shown as images.
- Metadata from file names, ComicInfo.xml and MetronInfo.xml, plus matching
  against ComicVine, Metron and the Grand Comics Database, with a
  library-wide match and review queue.
- Edited metadata written back to ComicInfo.xml / MetronInfo.xml in your
  files.
- Series, publisher (with aliases) and creator pages; full-text search.
- Admin and user roles with per-library access and age ratings.
- Library health checks for unreadable and unsupported files.
- Light and dark themes; installable as a PWA.
- Prometheus metrics on a separate port.
- Docker image at `ghcr.io/aroy-art/stashix`.

### Known issues

- The metrics listener (port 9568) has no authentication. `docker-compose.yml`
  does not publish it; if you publish it, bind it to localhost or a private
  interface.
- `X-Forwarded-For` is trusted from any client, so the IP shown in the
  sessions list can be spoofed.
- Library files with many made-up XML element names can, over many scans,
  exhaust the atom table and crash the server.

[Unreleased]: https://github.com/aroy-art/stashix/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/aroy-art/stashix/releases/tag/v0.1.0
[0.0.2]: https://github.com/aroy-art/stashix/releases/tag/v0.0.2
[0.0.1]: https://github.com/aroy-art/stashix/releases/tag/v0.0.1
