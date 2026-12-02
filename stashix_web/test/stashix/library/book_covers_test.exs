# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Library.BookCoversTest do
  # A book with several covers (sidecar variants plus the embedded one) must
  # still show once, with its main cover, everywhere books are listed.
  use Stashix.DataCase, async: true

  alias Stashix.{Health, Library, Repo}
  alias Stashix.Library.{Access, BookCover, Series}

  setup do
    root = Path.join(System.tmp_dir!(), "book-covers-#{System.unique_integer([:positive])}")
    {:ok, lib} = Library.create_library(%{name: "Comics", root_path: root, kind: :comics})
    series = Repo.insert!(%Series{name: "Saga", library_id: lib.id, path: Path.join(root, "Saga")})

    {:ok, book} =
      Library.create_book(%{
        title: "Saga 001",
        library_id: lib.id,
        series_id: series.id,
        type: "issue",
        issue_number: 1.0
      })

    {:ok, pub} = Library.get_or_create_publisher("Image")
    Repo.insert_all("book_publishers", [%{book_id: Ecto.UUID.dump!(book.id), publisher_id: Ecto.UUID.dump!(pub.id)}])

    cover = fn attrs -> Repo.insert!(struct(BookCover, Map.put(attrs, :book_id, book.id))) end
    main = cover.(%{path: Path.join(root, "Saga/Saga 001.jpg"), source: :sidecar, blurhash: "MAIN", main: true})
    cover.(%{path: Path.join(root, "Saga/Saga 001-1.jpg"), source: :sidecar, variant: 1, blurhash: "V1"})
    cover.(%{path: "/thumbs/#{book.id}.jpg", source: :embedded, blurhash: "EMB"})

    %{lib: lib, series: series, book: book, main: main, pub: pub}
  end

  test "lists show the book once, with its main cover", %{lib: lib, series: series, book: book, main: main} do
    access = Access.all()

    assert [%{id: id, cover: %{id: cover_id}}] = Library.list_books(lib.id, access: access)
    assert {id, cover_id} == {book.id, main.id}

    assert [%{cover: %{id: ^cover_id}}] = Library.list_all_issues(access: access, library_id: lib.id)
    assert [_] = Library.list_all_books(access: access, library_id: lib.id)
    assert [_] = Library.recent_books(access, lib.id)
    assert [%{cover: %{id: ^cover_id}}] = Library.search_all("Saga", access: access).issues

    assert %{books: [%{cover: %{id: ^cover_id}}]} = Library.get_series_with_books(access, series.id)
    assert Library.get_series_cover(access, series.id) == main.path
    assert Library.series_cover_blurhash_map(access, [series.id]) == %{series.id => "MAIN"}
    assert Library.random_cover_book_ids(access, 10) == [book.id]
  end

  test "the folder cover goes only to users who see the whole series",
       %{lib: lib, series: series, main: main} do
    {:ok, mature} =
      Library.create_book(%{
        title: "Saga 002",
        library_id: lib.id,
        series_id: series.id,
        type: "issue",
        issue_number: 2.0,
        age_rating: :mature
      })

    Repo.update_all(from(b in Stashix.Library.Book, where: b.id != ^mature.id), set: [age_rating: :everyone])
    folder = Path.join(series.path, "cover.jpg")
    Repo.insert!(%Stashix.Library.SeriesCover{series_id: series.id, path: folder, main: true, blurhash: "FOLDER"})
    # Not main: never served.
    Repo.insert!(%Stashix.Library.SeriesCover{series_id: series.id, path: Path.join(series.path, "poster.jpg")})

    kid = %Access{rules: [{lib.id, [:everyone], true}]}
    assert Library.get_series_cover(Access.all(), series.id) == folder
    assert %{path: ^folder} = Library.series_folder_cover(Access.all(), series)
    assert Library.get_series_cover(kid, series.id) == main.path
    assert Library.series_folder_cover(kid, series) == nil

    assert [%{path: ^folder}, %{}] = Library.list_series_covers(Access.all(), series.id)
    assert Library.list_series_covers(kid, series.id) == []
    [_, poster] = Library.list_series_covers(Access.all(), series.id)
    assert Library.get_series_folder_cover!(Access.all(), series.id, poster.id).id == poster.id
    assert_raise Ecto.NoResultsError, fn -> Library.get_series_folder_cover!(kid, series.id, poster.id) end

    # Cards: the blurhash matches the image each user gets.
    assert Library.series_cover_blurhash_map(Access.all(), [series.id]) == %{series.id => "FOLDER"}
    assert Library.series_cover_blurhash_map(kid, [series.id]) == %{series.id => "MAIN"}
  end

  test "the book's covers list every variant", %{book: book} do
    book = Repo.preload(book, [:cover, :covers])
    assert book.cover.blurhash == "MAIN"
    assert book.covers |> Enum.map(& &1.blurhash) |> Enum.sort() == ["EMB", "MAIN", "V1"]
  end

  test "publisher samples and health checks count the book once", %{lib: lib, book: book, pub: pub} do
    assert Library.publisher_sample_covers(Access.all(), [pub.id]) == %{pub.id => [{book.id, "MAIN"}]}
    assert Health.count_books_without_cover(lib.id) == 0
  end

  test "purging a book removes its rows but not library sidecars", %{book: book, main: main} do
    File.mkdir_p!(Path.dirname(main.path))
    File.write!(main.path, "jpeg")
    on_exit(fn -> File.rm_rf!(Path.dirname(Path.dirname(main.path))) end)

    assert {:ok, _} = Library.purge_book(book)
    assert Repo.aggregate(BookCover, :count) == 0
    assert File.exists?(main.path)
  end
end
