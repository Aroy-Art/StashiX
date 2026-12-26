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
    file = Repo.insert!(%BookFile{book_id: book.id, path: path, format: :epub, file_size: 10})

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
  end

  test "admins see active shares and revoke them", %{conn: conn, admin: admin, user: user, book: book} do
    {:ok, user} = Accounts.set_can_share(user, true)
    {:ok, share} = Shares.create(user, Access.for_user(user), book)

    {:ok, view, html} = conn |> log_in(admin) |> live(~p"/admin/shares")
    assert html =~ "Dune"
    assert html =~ "reader"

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
