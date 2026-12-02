# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.BookCoversLiveTest do
  use StashixWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Stashix.{Accounts, Library, Repo}
  alias Stashix.Auth.TokenHelper
  alias Stashix.Library.BookCover

  setup %{conn: conn} do
    {:ok, user} =
      Accounts.create_user(%{email: "bookcovers@example.com", username: "bookcovers", password: "password1234"})

    {:ok, access, refresh} = TokenHelper.generate_tokens(user)
    conn = Plug.Test.init_test_session(conn, %{"guardian_default_token" => access, "guardian_refresh_token" => refresh})

    {:ok, lib} = Library.create_library(%{name: "Comics", root_path: "/tmp/book-covers-live"})
    {:ok, _} = Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true})
    {:ok, book} = Library.create_book(%{title: "Saga 001", library_id: lib.id})

    main = Repo.insert!(%BookCover{book_id: book.id, path: "/nonexistent/Saga 001.jpg", source: :sidecar, main: true})
    %{conn: conn, book: book, main: main}
  end

  defp captions(view) do
    view
    |> element("dialog.lightbox")
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.find("figcaption span")
    |> Enum.map(&Floki.text/1)
  end

  test "one cover: no badge, no steps", %{conn: conn, book: book} do
    {:ok, view, _html} = live_canonical(conn, ~p"/book/#{book.id}")
    refute has_element?(view, ".cover-stack-top", "1/")
    refute has_element?(view, "dialog.lightbox [data-lightbox-step]")
    assert captions(view) == []
  end

  test "variants show in the lightbox, the embedded cover last, and follow rescans", %{conn: conn, book: book} do
    Repo.insert!(%BookCover{book_id: book.id, path: "/nonexistent/#{book.id}.jpg", source: :embedded})

    {:ok, view, _html} = live_canonical(conn, ~p"/book/#{book.id}")
    assert has_element?(view, ".cover-stack-top", "1/2")
    assert captions(view) == ["Cover 1 of 2", "Cover 2 of 2 · from the file"]

    Repo.insert!(%BookCover{book_id: book.id, path: "/nonexistent/Saga 001-2.jpg", source: :sidecar, variant: 2})
    send(view.pid, {:cover_updated, book.id})
    assert has_element?(view, ".cover-stack-top", "1/3")
    assert captions(view) == ["Cover 1 of 3", "Cover 2 of 3", "Cover 3 of 3 · from the file"]
  end

  test "an admin pins a variant from the lightbox's menu; others get no menu", %{conn: conn, book: book, main: main} do
    variant =
      Repo.insert!(%BookCover{book_id: book.id, path: "/nonexistent/Saga 001-1.jpg", source: :sidecar, variant: 1})

    {:ok, view, _html} = live_canonical(conn, ~p"/book/#{book.id}")
    refute has_element?(view, "#cover-menu-#{variant.id}")
    # Dropped when sent anyway.
    render_click(view, "pin_cover", %{"id" => variant.id})
    refute Repo.get!(BookCover, variant.id).pinned

    {:ok, admin} =
      Accounts.create_user(%{
        email: "pinadmin@example.com",
        username: "pinadmin",
        password: "password1234",
        role: :admin
      })

    {:ok, access, refresh} = TokenHelper.generate_tokens(admin)

    conn =
      Plug.Test.init_test_session(build_conn(), %{
        "guardian_default_token" => access,
        "guardian_refresh_token" => refresh
      })

    {:ok, view, _html} = live_canonical(conn, ~p"/book/#{book.id}")

    refute has_element?(view, "#cover-menu-#{main.id}")
    view |> element("#cover-menu-#{variant.id} [phx-click=pin_cover]") |> render_click()
    assert %{main: true, pinned: true} = Repo.get!(BookCover, variant.id)

    # The broadcast reorders the slides: the pinned one first, with a reset.
    assert render(view) =~ "Reset main cover"

    assert [first | _] =
             view
             |> element("dialog.lightbox")
             |> render()
             |> Floki.parse_fragment!()
             |> Floki.find("figure")
             |> Floki.attribute("data-lightbox-slide")

    assert first == variant.id

    view |> element("#cover-menu-#{variant.id} [phx-click=unpin_cover]") |> render_click()
    assert %{main: false, pinned: false} = Repo.get!(BookCover, variant.id)
  end
end
