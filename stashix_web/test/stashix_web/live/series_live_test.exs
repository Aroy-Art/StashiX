# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.SeriesLiveTest do
  use StashixWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Stashix.{Accounts, Library, Repo}
  alias Stashix.Auth.TokenHelper
  alias Stashix.Library.{Access, BookCover}
  alias Stashix.Scanner

  setup %{conn: conn} do
    {:ok, user} = Accounts.create_user(%{email: "series@example.com", username: "serieslive", password: "password1234"})
    {:ok, access, refresh} = TokenHelper.generate_tokens(user)

    conn =
      Plug.Test.init_test_session(conn, %{"guardian_default_token" => access, "guardian_refresh_token" => refresh})

    tmp = Path.join(System.tmp_dir!(), "stashix_series_#{System.unique_integer([:positive])}")
    series_dir = Path.join(tmp, "Kickdown (2024)")
    File.mkdir_p!(series_dir)
    on_exit(fn -> File.rm_rf!(tmp) end)

    for n <- 1..3, do: write_cbz(series_dir, "Kickdown 00#{n}.cbz")

    {:ok, lib} = Library.create_library(%{name: "Comics", root_path: tmp})
    {:ok, _} = Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true})
    Scanner.scan_sync(lib.id)

    # Not every fake page makes a thumbnail; make sure each book has a cover row.
    books = Library.list_books(lib.id, access: Access.all())

    for b <- books,
        do:
          Repo.insert!(%BookCover{book_id: b.id, path: "/nonexistent/#{b.id}.webp", main: true}, on_conflict: :nothing)

    %{conn: conn, user: user, series_id: hd(books).series_id}
  end

  test "data saver drops the fanned covers behind the hero cover", %{conn: conn, user: user, series_id: series_id} do
    {:ok, view, _html} = live_canonical(conn, ~p"/series/#{series_id}")
    assert has_element?(view, ".cover-stack-card")

    {:ok, _} = Accounts.update_ui_settings(user, %{"data_saver" => "on"})
    {:ok, view, _html} = live_canonical(conn, ~p"/series/#{series_id}")
    refute has_element?(view, ".cover-stack-card")
  end

  test "the summary renders clamped with a toggle", %{conn: conn, series_id: series_id} do
    {:ok, _} = Library.update_series(Library.get_series!(series_id), %{summary: "A long run of road racing."})

    {:ok, view, _html} = live_canonical(conn, ~p"/series/#{series_id}")
    assert has_element?(view, "#series-summary[phx-hook=ClampText] p.line-clamp-6", "A long run of road racing.")
    assert has_element?(view, "#series-summary button[aria-controls=series-summary-text]", "Show more")
  end

  test "the hero shows the folder cover from the database and follows its changes",
       %{conn: conn, series_id: series_id} do
    {:ok, view, _html} = live_canonical(conn, ~p"/series/#{series_id}")
    refute has_element?(view, "img[src^='/api/series/#{series_id}/cover']")

    Repo.insert!(%Stashix.Library.SeriesCover{
      series_id: series_id,
      path: "/nonexistent/cover.jpg",
      main: true,
      blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
    })

    send(view.pid, {:series_cover_updated, series_id})
    assert has_element?(view, "img[src^='/api/series/#{series_id}/cover']")

    {:ok, view, _html} = live_canonical(conn, ~p"/series/#{series_id}")
    assert has_element?(view, "img[src^='/api/series/#{series_id}/cover']")
    assert render(view) =~ "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
  end

  test "several folder covers: a 1/N badge and a lightbox that steps through them, main first",
       %{conn: conn, series_id: series_id} do
    poster = Repo.insert!(%Stashix.Library.SeriesCover{series_id: series_id, path: "/nonexistent/poster.jpg"})
    main = Repo.insert!(%Stashix.Library.SeriesCover{series_id: series_id, path: "/nonexistent/cover.jpg", main: true})

    {:ok, view, _html} = live_canonical(conn, ~p"/series/#{series_id}")
    assert has_element?(view, ".cover-stack-top", "1/2")

    slides = view |> element("dialog.lightbox") |> render() |> Floki.parse_fragment!()
    assert ["Cover 1 of 2", "Cover 2 of 2"] = slides |> Floki.find("figcaption span") |> Enum.map(&Floki.text/1)

    assert [first, second] = slides |> Floki.find("figure img") |> Floki.attribute("src")
    assert first =~ "/api/series/#{series_id}/covers/#{main.id}?"
    assert second =~ "/api/series/#{series_id}/covers/#{poster.id}?"
    assert has_element?(view, "dialog.lightbox [data-lightbox-step]")
  end

  defp write_cbz(dir, filename) do
    {:ok, {_, data}} = :zip.create(String.to_charlist(filename), [{~c"page1.jpg", "fake jpeg #{filename}"}], [:memory])
    File.write!(Path.join(dir, filename), data)
  end
end
