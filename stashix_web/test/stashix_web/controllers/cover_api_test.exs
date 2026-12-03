# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.CoverApiTest do
  use StashixWeb.ConnCase, async: true

  alias Stashix.{Accounts, Covers, Library, Repo}
  alias Stashix.Auth.TokenHelper
  alias Stashix.Library.{BookCover, Series, SeriesCover}

  setup %{conn: conn} do
    root = Path.join(System.tmp_dir!(), "cover-api-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(root, "Saga"))
    on_exit(fn -> File.rm_rf!(root) end)

    {:ok, user} = Accounts.create_user(%{email: "covers@example.com", username: "coverapi", password: "password1234"})
    {:ok, token, _refresh} = TokenHelper.generate_tokens(user)

    {:ok, lib} = Library.create_library(%{name: "Comics", root_path: root, kind: :comics})
    {:ok, _} = Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true})
    series = Repo.insert!(%Series{name: "Saga", library_id: lib.id, path: Path.join(root, "Saga")})
    {:ok, book} = Library.create_book(%{title: "Saga 001", library_id: lib.id, series_id: series.id})

    api = put_req_header(conn, "authorization", "Bearer #{token}")
    media = init_test_session(conn, guardian_default_token: token)
    %{api: api, media: media, root: root, book: book, series: series}
  end

  defp image(path, color) do
    File.write!(path, Image.new!(30, 40, color: color) |> Image.write!(:memory, suffix: ".jpg"))
    path
  end

  defp add(schema, attrs), do: Repo.insert!(struct(schema, attrs))

  test "a book's covers list main first and serve one by one",
       %{api: api, media: media, root: root, book: book} do
    stamp = %{mtime: ~U[2026-12-01 10:00:00Z], size: 123}

    embedded = add(BookCover, %{book_id: book.id, path: image(Path.join(root, "emb.jpg"), :green), source: :embedded})

    variant =
      add(
        BookCover,
        Map.merge(stamp, %{
          book_id: book.id,
          path: image(Path.join(root, "Saga/Saga 001-2.jpg"), :blue),
          source: :sidecar,
          variant: 2
        })
      )

    main =
      add(BookCover, %{
        book_id: book.id,
        path: image(Path.join(root, "Saga/Saga 001.jpg"), :red),
        source: :sidecar,
        main: true,
        blurhash: "MAIN"
      })

    assert %{"covers" => [first, second, third]} = api |> get(~p"/api/books/#{book.id}/covers") |> json_response(200)
    assert [first["id"], second["id"], third["id"]] == [main.id, variant.id, embedded.id]

    assert first == %{
             "id" => main.id,
             "source" => "sidecar",
             "variant" => 0,
             "main" => true,
             "pinned" => false,
             "blurhash" => "MAIN",
             # No stamp: the blurhash stands in.
             "url" => "/api/books/#{book.id}/covers/#{main.id}?v=#{Covers.version(%{blurhash: "MAIN"})}"
           }

    assert second["url"] == "/api/books/#{book.id}/covers/#{variant.id}?v=#{Covers.version(variant)}"

    conn = get(media, second["url"])
    assert response(conn, 200) == File.read!(variant.path)
    assert get(media, second["url"] <> "&s=sx") |> response(200)
  end

  test "another book's cover is not found", %{media: media, book: book, root: root} do
    {:ok, other} = Library.create_book(%{title: "Other", library_id: book.library_id})
    theirs = add(BookCover, %{book_id: other.id, path: image(Path.join(root, "o.jpg"), :red), main: true})

    assert_error_sent 404, fn -> get(media, ~p"/api/books/#{book.id}/covers/#{theirs.id}") end
  end

  test "a cover whose file is gone is a 404", %{media: media, book: book, root: root} do
    gone = add(BookCover, %{book_id: book.id, path: Path.join(root, "gone.jpg"), main: true})
    assert %{"error" => _} = media |> get(~p"/api/books/#{book.id}/covers/#{gone.id}") |> json_response(404)
  end

  test "a series' folder covers", %{api: api, media: media, series: series} do
    folder = add(SeriesCover, %{series_id: series.id, path: image(Path.join(series.path, "folder.jpg"), :blue)})

    cover =
      add(SeriesCover, %{series_id: series.id, path: image(Path.join(series.path, "cover.jpg"), :red), main: true})

    assert %{"covers" => [%{"id" => first, "source" => "folder"}, %{"id" => second, "url" => url}]} =
             api |> get(~p"/api/series/#{series.id}/covers") |> json_response(200)

    assert [first, second] == [cover.id, folder.id]
    assert media |> get(url) |> response(200) == File.read!(folder.path)
  end

  test "pinning is for admins", %{api: api, book: book, root: root, series: series, conn: conn} do
    base =
      add(BookCover, %{
        book_id: book.id,
        path: image(Path.join(root, "Saga/Saga 001.jpg"), :red),
        source: :sidecar,
        main: true
      })

    variant =
      add(BookCover, %{
        book_id: book.id,
        path: image(Path.join(root, "Saga/Saga 001-1.jpg"), :blue),
        source: :sidecar,
        variant: 1
      })

    assert %{"error" => "forbidden"} =
             api |> put(~p"/api/books/#{book.id}/covers/#{variant.id}/pin") |> json_response(403)

    {:ok, admin} =
      Accounts.create_user(%{
        email: "coveradmin@example.com",
        username: "coveradmin",
        password: "password1234",
        role: :admin
      })

    {:ok, token, _} = TokenHelper.generate_tokens(admin)
    admin_api = put_req_header(conn, "authorization", "Bearer #{token}")

    assert %{"covers" => [%{"id" => first, "main" => true, "pinned" => true}, %{"id" => second}]} =
             admin_api |> put(~p"/api/books/#{book.id}/covers/#{variant.id}/pin") |> json_response(200)

    assert {first, second} == {variant.id, base.id}

    assert %{"covers" => [%{"id" => ^second, "main" => true, "pinned" => false} | _]} =
             admin_api |> delete(~p"/api/books/#{book.id}/covers/#{variant.id}/pin") |> json_response(200)

    folder = add(SeriesCover, %{series_id: series.id, path: image(Path.join(series.path, "folder.jpg"), :blue)})
    add(SeriesCover, %{series_id: series.id, path: image(Path.join(series.path, "cover.jpg"), :red), main: true})

    assert %{"covers" => [%{"id" => pinned, "pinned" => true} | _]} =
             admin_api |> put(~p"/api/series/#{series.id}/covers/#{folder.id}/pin") |> json_response(200)

    assert pinned == folder.id
  end

  test "no covers is an empty list", %{api: api, book: book, series: series} do
    assert %{"covers" => []} = api |> get(~p"/api/books/#{book.id}/covers") |> json_response(200)
    assert %{"covers" => []} = api |> get(~p"/api/series/#{series.id}/covers") |> json_response(200)
  end
end
