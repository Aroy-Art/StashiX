# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.NotesLiveTest do
  use StashixWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Stashix.{Accounts, Annotations, Library}
  alias Stashix.Auth.TokenHelper
  alias Stashix.Library.Access

  setup %{conn: conn} do
    {:ok, user} = Accounts.create_user(%{email: "n@example.com", username: "noter", password: "password1234"})
    {:ok, lib} = Library.create_library(%{name: "Books", root_path: "/tmp/notes-live"})
    {:ok, _} = Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true})
    {:ok, dune} = Library.create_book(%{title: "Dune", library_id: lib.id})
    {:ok, saga} = Library.create_book(%{title: "Saga", issue_number: 3, library_id: lib.id})
    epub = %{"type" => "epub", "cfi" => "epubcfi(/6/4!/4)"}

    {:ok, hl} =
      Annotations.create(Access.all(), user.id, dune, %{
        "kind" => "highlight",
        "color" => "yellow",
        "locator" => epub,
        "text" => "Fear is the mind-killer"
      })

    {:ok, note} =
      Annotations.create(Access.all(), user.id, saga, %{
        "kind" => "note",
        "locator" => %{"type" => "image", "page" => 6},
        "note" => "Lovely splash page"
      })

    {:ok, access, refresh} = TokenHelper.generate_tokens(user)
    conn = Plug.Test.init_test_session(conn, %{"guardian_default_token" => access, "guardian_refresh_token" => refresh})
    %{conn: conn, dune: dune, saga: saga, hl: hl, note: note}
  end

  test "the user menu leads to notes, grouped by book", %{conn: conn, dune: dune, saga: saga, hl: hl, note: note} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, ~s|#user-menu a[href="/notes"]|)

    {:ok, view, _html} = live(conn, ~p"/notes")
    assert has_element?(view, "#notes-book-#{dune.id} #annotation-#{hl.id}", "Fear is the mind-killer")
    assert has_element?(view, "#notes-book-#{saga.id} h2", "#3 – Saga")
    assert has_element?(view, "#notes-book-#{saga.id} #annotation-#{note.id}", "Page 7")
    assert has_element?(view, ~s|a[href="/api/annotations/export?format=md"]|)
    assert has_element?(view, ~s|#annotation-#{hl.id} a[href="/read/#{Phoenix.Param.to_param(dune)}?at=#{hl.id}"]|)
  end

  test "kind and search narrow the list", %{conn: conn, dune: dune, saga: saga} do
    {:ok, view, _html} = live(conn, ~p"/notes")

    view |> element("#notes-kinds button", "Notes") |> render_click()
    assert_patch(view, ~p"/notes?kind=note")
    refute has_element?(view, "#notes-book-#{dune.id}")
    assert has_element?(view, "#notes-book-#{saga.id}")

    view |> element("#notes-kinds button", "All") |> render_click()
    assert_patch(view, ~p"/notes")

    view |> form("#notes-search", %{q: "mind"}) |> render_change()
    assert_patch(view, ~p"/notes?q=mind")
    assert has_element?(view, "#notes-book-#{dune.id}")
    refute has_element?(view, "#notes-book-#{saga.id}")

    view |> form("#notes-search", %{q: "nothing like this"}) |> render_change()
    assert has_element?(view, "#notes-empty", "Nothing matches")
  end

  test "an empty page says how to make notes", %{conn: conn} do
    {:ok, u} = Accounts.create_user(%{email: "e@example.com", username: "empty", password: "password1234"})
    {:ok, access, refresh} = TokenHelper.generate_tokens(u)
    conn = Plug.Test.init_test_session(conn, %{"guardian_default_token" => access, "guardian_refresh_token" => refresh})
    {:ok, view, _html} = live(conn, ~p"/notes")
    assert has_element?(view, "#notes-empty", "No notes yet")
  end

  test "a marked area's picture opens a lightbox; the row opens the reader", %{conn: conn, saga: saga, note: note} do
    Stashix.Repo.update!(Ecto.Changeset.change(note, preview: "#{note.id}.jpg"))
    {:ok, view, _html} = live(conn, ~p"/notes")

    assert has_element?(
             view,
             ~s|#annotation-#{note.id} button[phx-click*="annotation-#{note.id}-lightbox"] img[src="/api/annotations/#{note.id}/preview"]|
           )

    assert has_element?(view, ~s|dialog#annotation-#{note.id}-lightbox img[src="/api/annotations/#{note.id}/region"]|)
    assert has_element?(view, ~s|#annotation-#{note.id} a[href^="/read/#{Phoenix.Param.to_param(saga)}"]|, "Page 7")
    refute has_element?(view, ~s|#annotation-#{note.id} a button|)
  end
end
