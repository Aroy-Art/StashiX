# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.CoverUrlTest do
  use ExUnit.Case, async: true

  alias Stashix.Covers
  alias Stashix.Library.{Book, BookCover}
  alias StashixWeb.CoverUrl

  @cover %BookCover{path: "/l/a.jpg", mtime: ~U[2026-12-01 10:00:00Z], size: 10}

  test "a book's URL carries its main cover's version when the cover is loaded" do
    v = Covers.version(@cover)
    assert CoverUrl.book(%Book{id: "b", cover: @cover}) == "/api/books/b/cover?v=#{v}"
    assert CoverUrl.book(%Book{id: "b", cover: @cover}, s: "l") == "/api/books/b/cover?v=#{v}&s=l"
    assert CoverUrl.book(%Book{id: "b"}, s: "l") == "/api/books/b/cover?s=l"
    assert CoverUrl.book(%{id: "b"}) == "/api/books/b/cover"
  end

  test "a new file, a new stamp or a new place is a new version" do
    v = Covers.version(@cover)
    refute Covers.version(%{@cover | size: 11}) == v
    refute Covers.version(%{@cover | mtime: ~U[2026-12-01 10:00:01Z]}) == v
    refute Covers.version(%{@cover | path: "/l/b.jpg"}) == v
  end

  test "without a stamp the blurhash stands in" do
    assert Covers.version(%BookCover{blurhash: "LKO2?U%2Tw=w"}) == Covers.version(%{blurhash: "LKO2?U%2Tw=w"})
    assert Covers.version(%BookCover{}) == nil
    assert CoverUrl.series(%{id: "s", cover_blurhash: nil}) == "/api/series/s/cover"

    assert CoverUrl.series(%{id: "s", cover_blurhash: "X"}) ==
             "/api/series/s/cover?v=#{Covers.version(%{blurhash: "X"})}"
  end

  test "put_query adds to a query already there and skips nil" do
    assert CoverUrl.put_query("/x?s=s", v: "1") == "/x?s=s&v=1"
    assert CoverUrl.put_query("/x", v: nil, s: "m") == "/x?s=m"
    assert CoverUrl.put_query("/x", v: nil) == "/x"
  end
end
