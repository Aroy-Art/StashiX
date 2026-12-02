# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.CoversSyncTest do
  use Stashix.DataCase, async: false

  alias Stashix.{Covers, Library, Repo}
  alias Stashix.Library.BookCover

  setup do
    dir = Path.join(System.tmp_dir!(), "covers-sync-#{System.unique_integer([:positive])}")
    thumbs = Path.join(dir, ".thumbs")
    File.mkdir_p!(thumbs)
    old_thumbs = Application.get_env(:stashix, :thumbnail_dir)
    Application.put_env(:stashix, :thumbnail_dir, thumbs)

    on_exit(fn ->
      # Other tests delete the key; putting back nil would hide the default.
      if old_thumbs,
        do: Application.put_env(:stashix, :thumbnail_dir, old_thumbs),
        else: Application.delete_env(:stashix, :thumbnail_dir)

      File.rm_rf!(dir)
    end)

    {:ok, lib} = Library.create_library(%{name: "Comics", root_path: dir, kind: :comics})
    {:ok, book} = Library.create_book(%{title: "Saga 001", library_id: lib.id, type: "standalone"})
    cbz = Path.join(dir, "Saga 001.cbz")
    write_cbz(cbz, :blue)
    Phoenix.PubSub.subscribe(Stashix.PubSub, "scan:#{lib.id}")

    %{dir: dir, thumbs: thumbs, book: book, cbz: cbz}
  end

  defp image(color), do: Image.new!(8, 12, color: color) |> Image.write!(:memory, suffix: ".jpg")

  defp write_cbz(path, color) do
    {:ok, _} = :zip.create(String.to_charlist(path), [{~c"page001.jpg", image(color)}])
  end

  defp write_image(dir, name, color \\ :red), do: File.write!(Path.join(dir, name), image(color))

  defp covers(book) do
    from(c in BookCover, where: c.book_id == ^book.id, order_by: [c.source, c.variant])
    |> Repo.all()
    |> Enum.map(&{&1.source, Path.basename(&1.path), &1.variant, &1.main})
  end

  test "a book with no sidecar gets its embedded cover as main", %{book: book, cbz: cbz} do
    assert %BookCover{source: :embedded, main: true, blurhash: hash} = Covers.sync_book_covers(book, cbz)
    assert hash
    assert covers(book) == [{:embedded, "#{book.id}.jpg", 0, true}]
    assert_received {:cover_updated, _}
  end

  test "sidecars and variants are stored; the base sidecar is main", %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001-2.png")
    write_image(dir, "Saga 001.jpg")

    main = Covers.sync_book_covers(book, cbz)
    assert {main.source, main.path, main.blurhash != nil} == {:sidecar, Path.join(dir, "Saga 001.jpg"), true}

    assert covers(book) == [
             {:embedded, "#{book.id}.jpg", 0, false},
             {:sidecar, "Saga 001.jpg", 0, true},
             {:sidecar, "Saga 001-2.png", 2, false}
           ]
  end

  test "with only variants, the lowest is main", %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001-10.jpg")
    write_image(dir, "Saga 001-2.jpg")
    assert Path.basename(Covers.sync_book_covers(book, cbz).path) == "Saga 001-2.jpg"
  end

  test "a second sync with nothing changed touches nothing", %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001.jpg")
    Covers.sync_book_covers(book, cbz)
    assert_received {:cover_updated, _}

    before = Repo.all(BookCover) |> Map.new(&{&1.id, &1.updated_at})
    Covers.sync_book_covers(book, cbz)
    refute_received {:cover_updated, _}
    assert Repo.all(BookCover) |> Map.new(&{&1.id, &1.updated_at}) == before
  end

  test "a replaced sidecar gets a new blurhash", %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001.jpg", :red)
    %{blurhash: red} = Covers.sync_book_covers(book, cbz)

    path = Path.join(dir, "Saga 001.jpg")
    File.write!(path, Image.new!(16, 24, color: :green) |> Image.write!(:memory, suffix: ".jpg"))
    File.touch!(path, System.os_time(:second) + 5)

    assert %{blurhash: green} = Covers.sync_book_covers(book, cbz)
    assert green != red
  end

  test "a deleted sidecar's row goes and main falls back", %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001.jpg")
    write_image(dir, "Saga 001-1.jpg")
    Covers.sync_book_covers(book, cbz)

    File.rm!(Path.join(dir, "Saga 001.jpg"))
    assert Path.basename(Covers.sync_book_covers(book, cbz).path) == "Saga 001-1.jpg"

    File.rm!(Path.join(dir, "Saga 001-1.jpg"))
    assert %{source: :embedded, main: true} = Covers.sync_book_covers(book, cbz)
    assert covers(book) == [{:embedded, "#{book.id}.jpg", 0, true}]
    assert File.exists?(cbz)
  end

  test "a pinned cover stays main while its file exists", %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001.jpg")
    write_image(dir, "Saga 001-1.jpg")
    Covers.sync_book_covers(book, cbz)

    Repo.update_all(from(c in BookCover, where: c.book_id == ^book.id and c.variant == 1), set: [pinned: true])
    assert Path.basename(Covers.sync_book_covers(book, cbz).path) == "Saga 001-1.jpg"

    File.rm!(Path.join(dir, "Saga 001-1.jpg"))
    assert Path.basename(Covers.sync_book_covers(book, cbz).path) == "Saga 001.jpg"
  end

  test "pin/1 makes a cover main through rescans; unpin/1 and a deleted file go back to the rule",
       %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001.jpg")
    write_image(dir, "Saga 001-1.jpg")
    Covers.sync_book_covers(book, cbz)
    assert_received {:cover_updated, _}

    embedded = Repo.get_by!(BookCover, book_id: book.id, source: :embedded)
    assert %{id: id, main: true, pinned: true} = Covers.pin(embedded)
    assert id == embedded.id
    assert_received {:cover_updated, book_id}
    assert book_id == book.id

    # Rescans keep it, file changes and all.
    assert Covers.sync_book_covers(book, cbz).id == embedded.id
    write_image(dir, "Saga 001-1.jpg", :blue)
    assert Covers.sync_book_covers(book, cbz).id == embedded.id

    # Pinning another moves the pin.
    variant = Repo.get_by!(BookCover, book_id: book.id, variant: 1)
    Covers.pin(variant)
    assert [%{id: pinned}] = Repo.all(from c in BookCover, where: c.book_id == ^book.id and c.pinned)
    assert pinned == variant.id

    assert covers(book) == [
             {:embedded, "#{book.id}.jpg", 0, false},
             {:sidecar, "Saga 001.jpg", 0, false},
             {:sidecar, "Saga 001-1.jpg", 1, true}
           ]

    assert Path.basename(Covers.unpin(variant).path) == "Saga 001.jpg"
    refute Repo.exists?(from c in BookCover, where: c.book_id == ^book.id and c.pinned)

    Covers.pin(variant)
    File.rm!(Path.join(dir, "Saga 001-1.jpg"))
    assert Path.basename(Covers.sync_book_covers(book, cbz).path) == "Saga 001.jpg"
  end

  test "the embedded cover is only extracted again when the book changes", %{book: book, cbz: cbz} do
    %{path: thumb} = Covers.sync_book_covers(book, cbz)
    File.write!(thumb, "marker")

    Covers.sync_book_covers(book, cbz)
    assert File.read!(thumb) == "marker"

    write_cbz(cbz, :green)
    File.touch!(cbz, System.os_time(:second) + 5)
    Covers.sync_book_covers(book, cbz)
    assert File.read!(thumb) != "marker"
  end

  test "Calibre's image ranks like a base sidecar", %{dir: dir, book: book, cbz: cbz} do
    write_image(dir, "Saga 001-1.jpg")
    calibre = Path.join(dir, "elsewhere.jpg")
    File.write!(calibre, image(:red))

    assert %{source: :calibre, path: ^calibre} = Covers.sync_book_covers(book, cbz, calibre)
  end

  test "AVIF and animated GIF sidecars give covers with blurhashes", %{dir: dir, book: book, cbz: cbz} do
    red = Image.new!(8, 12, color: :red)
    File.write!(Path.join(dir, "Saga 001.avif"), Image.write!(red, :memory, suffix: ".avif"))

    # Two frames, red then green: the blurhash is the first frame's.
    tall = Image.join!([red, Image.new!(8, 12, color: :green)], across: 1)
    {:ok, anim} = Image.mutate(tall, &Vix.Vips.MutableImage.set(&1, "page-height", :gint, 12))
    File.write!(Path.join(dir, "Saga 001-1.gif"), Image.write!(anim, :memory, suffix: ".gif"))
    File.write!(Path.join(dir, "red.gif"), Image.write!(red, :memory, suffix: ".gif"))

    assert %{source: :sidecar, blurhash: avif_hash} = Covers.sync_book_covers(book, cbz)
    assert avif_hash

    gif = Repo.get_by!(BookCover, book_id: book.id, variant: 1)
    assert gif.blurhash == Covers.blurhash(Path.join(dir, "red.gif"))
  end

  describe "sync_series_covers/1" do
    setup %{dir: dir, book: book} do
      folder = Path.join(dir, "Saga")
      File.mkdir_p!(folder)
      {:ok, lib} = {:ok, Repo.preload(book, :library).library}
      series = Repo.insert!(%Stashix.Library.Series{name: "Saga", library_id: lib.id, path: folder})
      Phoenix.PubSub.subscribe(Stashix.PubSub, Covers.series_cover_topic(series.id))
      %{folder: folder, series: series}
    end

    defp series_covers(series) do
      from(c in Stashix.Library.SeriesCover, where: c.series_id == ^series.id, order_by: [c.variant, c.path])
      |> Repo.all()
      |> Enum.map(&{Path.basename(&1.path), &1.variant, &1.main})
    end

    test "cover beats folder beats poster; all are kept", %{folder: folder, series: series} do
      write_image(folder, "poster.jpg")
      write_image(folder, "folder.jpg")
      write_image(folder, "cover-1.jpg")

      assert %{path: path, blurhash: hash} = Covers.sync_series_covers(series)
      assert {Path.basename(path), hash != nil} == {"folder.jpg", true}
      assert_received {:series_cover_updated, _}

      write_image(folder, "Cover.png")
      assert Path.basename(Covers.sync_series_covers(series).path) == "Cover.png"

      assert series_covers(series) == [
               {"Cover.png", 0, true},
               {"folder.jpg", 0, false},
               {"poster.jpg", 0, false},
               {"cover-1.jpg", 1, false}
             ]
    end

    test "a pinned folder cover stays main", %{folder: folder, series: series} do
      write_image(folder, "cover.jpg")
      write_image(folder, "poster.jpg")
      Covers.sync_series_covers(series)
      assert_received {:series_cover_updated, _}

      poster = Repo.get_by!(Stashix.Library.SeriesCover, series_id: series.id, main: false)
      Covers.pin(poster)
      assert_received {:series_cover_updated, _}
      assert Covers.sync_series_covers(series).id == poster.id

      Covers.unpin(poster)
      assert series_covers(series) == [{"cover.jpg", 0, true}, {"poster.jpg", 0, false}]
    end

    test "with only variants, the best name wins, then the lowest number", %{folder: folder, series: series} do
      write_image(folder, "poster-1.jpg")
      write_image(folder, "cover-3.jpg")
      write_image(folder, "cover-2.jpg")
      assert Path.basename(Covers.sync_series_covers(series).path) == "cover-2.jpg"
    end

    test "removed files drop their rows; an unchanged folder broadcasts nothing", %{folder: folder, series: series} do
      write_image(folder, "cover.jpg")
      Covers.sync_series_covers(series)
      assert_received {:series_cover_updated, _}

      Covers.sync_series_covers(series)
      refute_received {:series_cover_updated, _}

      File.rm!(Path.join(folder, "cover.jpg"))
      assert Covers.sync_series_covers(series) == nil
      assert series_covers(series) == []
      assert_received {:series_cover_updated, _}
    end
  end

  test "pick_main/1 order" do
    c = fn attrs -> struct(BookCover, Map.merge(%{path: "/x.jpg", variant: 0, pinned: false}, attrs)) end
    emb = c.(%{source: :embedded})
    v1 = c.(%{source: :sidecar, variant: 1, path: "/b-1.jpg"})
    cal = c.(%{source: :calibre, path: "/cover.jpg"})
    base = c.(%{source: :sidecar, path: "/b.jpg"})

    assert Covers.pick_main([emb, v1, cal, base]) == base
    assert Covers.pick_main([emb, v1, cal]) == cal
    assert Covers.pick_main([emb, v1]) == v1
    assert Covers.pick_main([emb]) == emb
    assert Covers.pick_main([emb, base, %{v1 | pinned: true}]).variant == 1
    assert Covers.pick_main([]) == nil
  end
end
