# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.CoversTest do
  use ExUnit.Case, async: true

  alias Stashix.Covers

  setup do
    dir = Path.join(System.tmp_dir!(), "covers-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp touch(dir, names), do: Enum.each(names, &File.write!(Path.join(dir, &1), "x"))

  defp found(dir, book) do
    dir |> Path.join(book) |> Covers.find_book_sidecars() |> Enum.map(&{Path.basename(&1.path), &1.variant})
  end

  describe "variant_of/3" do
    test "the base stem is variant 0" do
      assert Covers.variant_of("Batman 001", "Batman 001") == 0
    end

    test "every separator gives a variant" do
      for {name, n} <- [
            {"Batman 001-1", 1},
            {"Batman 001_2", 2},
            {"Batman 001 (3)", 3},
            {"Batman 001.4", 4},
            {"Batman 001-12", 12}
          ],
          do: assert(Covers.variant_of(name, "Batman 001") == n, name)
    end

    test "a plain space, a missing number or other text is not a variant" do
      for name <- ["Batman 001 2", "Batman 001-", "Batman 001-a", "Batman 001 (2", "Batman 0012", "Batman 002"],
          do: assert(Covers.variant_of(name, "Batman 001") == nil, name)
    end

    test "an image named exactly like another book is that book's" do
      assert Covers.variant_of("Batman 001-1", "Batman 001", ["Batman 001", "Batman 001-1"]) == nil
      assert Covers.variant_of("Batman 001-1", "Batman 001-1", ["Batman 001", "Batman 001-1"]) == 0
    end
  end

  describe "find_book_sidecars/1" do
    test "nothing next to the book", %{dir: dir} do
      touch(dir, ["book.cbz"])
      assert found(dir, "book.cbz") == []
    end

    test "base first, variants in number order, -2 before -10", %{dir: dir} do
      touch(dir, ["book.cbz", "book-10.jpg", "book-2.png", "book.jpg", "book (1).webp", "notes.txt"])
      assert found(dir, "book.cbz") == [{"book.jpg", 0}, {"book (1).webp", 1}, {"book-2.png", 2}, {"book-10.jpg", 10}]
    end

    test "ties sort by file name", %{dir: dir} do
      touch(dir, ["book.cbz", "book_1.jpg", "book-1.jpg", "book.png", "book.jpg"])
      assert found(dir, "book.cbz") == [{"book.jpg", 0}, {"book.png", 0}, {"book-1.jpg", 1}, {"book_1.jpg", 1}]
    end

    test "extensions match in any case, AVIF and GIF included", %{dir: dir} do
      touch(dir, ["book.cbz", "book.JPG", "book-1.Avif", "book-2.gif", "book-3.bmp"])
      assert found(dir, "book.cbz") == [{"book.JPG", 0}, {"book-1.Avif", 1}, {"book-2.gif", 2}]
    end

    test "the exact stem wins over a variant", %{dir: dir} do
      touch(dir, ["Batman 001.cbz", "Batman 001-1.cbz", "Batman 001.jpg", "Batman 001-1.jpg", "Batman 001-2.jpg"])
      assert found(dir, "Batman 001.cbz") == [{"Batman 001.jpg", 0}, {"Batman 001-2.jpg", 2}]
      assert found(dir, "Batman 001-1.cbz") == [{"Batman 001-1.jpg", 0}]
    end

    test "a book named like the start of another doesn't take its covers", %{dir: dir} do
      touch(dir, ["Saga 1.cbz", "Saga 10.cbz", "Saga 10.jpg"])
      assert found(dir, "Saga 1.cbz") == []
    end

    test "stamps each file", %{dir: dir} do
      touch(dir, ["book.cbz"])
      File.write!(Path.join(dir, "book.jpg"), "12345")
      assert [%{source: :sidecar, size: 5, mtime: %DateTime{}}] = Covers.find_book_sidecars(Path.join(dir, "book.cbz"))
    end

    test "Calibre's cover.jpg comes after the sidecars, only with a metadata.opf", %{dir: dir} do
      touch(dir, ["Dune.epub", "cover.jpg"])
      assert found(dir, "Dune.epub") == []

      touch(dir, ["metadata.opf", "Dune-1.jpg"])

      assert [%{source: :sidecar, variant: 1}, %{source: :calibre, variant: 0, path: path}] =
               Covers.find_book_sidecars(Path.join(dir, "Dune.epub"))

      assert Path.basename(path) == "cover.jpg"
    end

    test "a missing folder finds nothing" do
      assert Covers.find_book_sidecars("/nonexistent/dir/book.cbz") == []
    end
  end

  describe "find_series_covers/1" do
    defp series_found(dir), do: dir |> Covers.find_series_covers() |> Enum.map(&{Path.basename(&1.path), &1.variant})

    test "cover, folder and poster names and their variants, any case", %{dir: dir} do
      touch(dir, [
        "Cover.JPG",
        "cover-2.png",
        "folder.webp",
        "Poster (1).avif",
        "covers.jpg",
        "Batman 001.jpg",
        "cover.txt"
      ])

      assert series_found(dir) == [
               {"Cover.JPG", 0},
               {"folder.webp", 0},
               {"Poster (1).avif", 1},
               {"cover-2.png", 2}
             ]

      assert Enum.all?(Covers.find_series_covers(dir), &(&1.source == :folder))
    end

    test "a Calibre book folder has no series covers", %{dir: dir} do
      touch(dir, ["cover.jpg", "metadata.opf", "Dune.epub"])
      assert series_found(dir) == []
    end

    test "series_cover_name?/1" do
      assert Covers.series_cover_name?("folder_3.gif")
      refute Covers.series_cover_name?("folder 3.gif")
      refute Covers.series_cover_name?("cover.xml")
    end
  end
end
