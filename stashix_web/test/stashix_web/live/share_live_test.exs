# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.ShareLiveTest do
  use StashixWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Stashix.{Accounts, Library, Repo, Shares}
  alias Stashix.Auth.TokenHelper
  alias Stashix.Library.{Access, BookFile}

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp} do
    {:ok, admin} =
      Accounts.create_user(%{email: "a@example.com", username: "boss", password: "password1234", role: "admin"})

    {:ok, user} = Accounts.create_user(%{email: "u@example.com", username: "reader", password: "password1234"})
    {:ok, lib} = Library.create_library(%{name: "Books", root_path: tmp})

    {:ok, _} =
      Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true, can_download: true})

    {:ok, book} = Library.create_book(%{title: "Dune", library_id: lib.id, type: "standalone"})
    path = Path.join(tmp, "Dune.epub")
    File.write!(path, "epub bytes")
    file = Repo.insert!(%BookFile{book_id: book.id, path: path, format: :epub, file_size: 10, content_kind: :text})

    %{admin: admin, user: user, book: book, epub: file}
  end

  defp log_in(conn, user) do
    {:ok, access, refresh} = TokenHelper.generate_tokens(user)
    Plug.Test.init_test_session(conn, %{"guardian_default_token" => access, "guardian_refresh_token" => refresh})
  end

  test "anyone with the link sees the book and downloads it", %{conn: conn, admin: admin, book: book, epub: file} do
    {:ok, share} = Shares.create(admin, Access.all(), book)
    token = Shares.token(share)

    {:ok, _view, html} = live(conn, ~p"/share/#{token}")
    assert html =~ "Dune"
    assert html =~ "Shared by boss"

    conn = get(build_conn(), ~p"/share/#{token}/files/#{file.id}")
    assert conn.status == 200
    assert conn.resp_body == "epub bytes"
    assert [%{download_count: 1}] = Shares.list_active()

    assert get(build_conn(), ~p"/share/#{token}/files/#{Ecto.UUID.generate()}").status == 404
  end

  test "a read-only link opens the reader as a guest, with no downloads", %{
    conn: conn,
    admin: admin,
    book: book,
    epub: file
  } do
    {:ok, share} = Shares.create(admin, Access.all(), book, allow_download: false)
    token = Shares.token(share)

    {:ok, view, html} = live(conn, ~p"/share/#{token}")
    assert html =~ "Read"
    refute has_element?(view, ~s(a[href="/share/#{token}/files/#{file.id}"]))
    assert get(build_conn(), ~p"/share/#{token}/files/#{file.id}").status == 404
    assert get(build_conn(), ~p"/share/#{token}/download").status == 404

    # Read: the link goes into the session, then the guest reader.
    conn = get(build_conn(), ~p"/share/#{token}/open/#{book.id}")
    assert redirected_to(conn) == ~p"/share/#{token}/read/#{book}"
    assert get_session(conn, "share_grants") == [token]

    session = %{"share_grants" => [token]}

    # The page reader moves an EPUB to the text reader, under the link.
    assert {:error, {:live_redirect, %{to: to}}} =
             build_conn() |> Plug.Test.init_test_session(session) |> live(~p"/share/#{token}/read/#{book}")

    assert to == ~p"/share/#{token}/read/#{book}/text"
    {:ok, reader, _html} = build_conn() |> Plug.Test.init_test_session(session) |> live(to)
    refute has_element?(reader, "#bookmark-toggle")
    assert has_element?(reader, ~s(#epub-reader[data-readonly="true"]))

    # The grant opens the book's file for the reader, not the download.
    media = build_conn() |> Plug.Test.init_test_session(session)
    assert get(media, ~p"/api/books/#{book.id}/file?format=epub").status == 200
    assert get(media, ~p"/api/books/#{book.id}/download").status == 401
    assert build_conn() |> get(~p"/api/books/#{book.id}/file?format=epub") |> Map.get(:status) == 401
  end

  test "the guest reader without the grant goes through the link first", %{conn: conn, admin: admin, book: book} do
    {:ok, share} = Shares.create(admin, Access.all(), book)
    token = Shares.token(share)

    assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/share/#{token}/read/#{book}/text")
    assert to == "/share/#{token}/open/#{Phoenix.Param.to_param(book)}"
  end

  test "a revoked link shows it has expired", %{conn: conn, admin: admin, book: book, epub: file} do
    {:ok, share} = Shares.create(admin, Access.all(), book)
    token = Shares.token(share)
    Shares.revoke(admin, share.id)

    {:ok, _view, html} = live(conn, ~p"/share/#{token}")
    assert html =~ "Link expired"
    assert get(build_conn(), ~p"/share/#{token}/files/#{file.id}").status == 404
  end

  test "the share button shows only to users allowed to share", %{conn: conn, user: user, book: book} do
    {:ok, view, _html} = conn |> log_in(user) |> live(~p"/book/#{book}")
    refute has_element?(view, "#share-button")

    {:ok, _} = Accounts.set_can_share(user, true)
    {:ok, view, _html} = build_conn() |> log_in(user) |> live(~p"/book/#{book}")
    view |> element("#share-button button", "Share") |> render_click()
    expires_on = Date.add(Date.utc_today(), 7)
    view |> element("#share-button-form") |> render_submit(%{"expires_on" => Date.to_iso8601(expires_on)})
    assert [share] = Shares.list_for(user, book)
    assert DateTime.to_date(share.expires_at) == expires_on
    assert render(view) =~ Shares.token(share)
    # The new link is copied to the clipboard.
    assert_push_event(view, "copy", %{id: id})
    assert id == "share-button-copy-#{share.id}"

    view |> element("#share-button-download-#{share.id}") |> render_click()
    assert [%{allow_download: allow}] = Shares.list_for(user, book)
    assert allow == not share.allow_download
  end

  test "admins see active shares and revoke them", %{conn: conn, admin: admin, user: user, book: book} do
    {:ok, user} = Accounts.set_can_share(user, true)
    {:ok, share} = Shares.create(user, Access.for_user(user), book)

    {:ok, view, html} = conn |> log_in(admin) |> live(~p"/admin/shares")
    assert html =~ "Dune"
    assert html =~ "reader"
    # The link, to copy or open again.
    assert html =~ "/share/#{Shares.token(share)}"

    view |> element("#share-download-#{share.id}") |> render_click()
    assert [%{allow_download: false}] = Shares.list_active()

    render_click(view, "revoke_share", %{"id" => share.id})
    assert Shares.list_active() == []
    refute render(view) =~ "share-#{share.id}"
  end

  test "admins allow a user to share", %{conn: conn, admin: admin, user: user} do
    {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/admin/users")
    render_click(view, "show_user_permissions", %{"id" => user.id})

    view
    |> form("#desktop-share-permission-form-#{user.id}", %{can_share: "true"})
    |> render_change()

    assert Accounts.get_user!(user.id).can_share
  end
end
