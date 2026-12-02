# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.UnusedThumbnailsTest do
  # Changes :thumbnail_dir, which other tests read.
  use StashixWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Stashix.{Accounts, Health, Library, Repo}
  alias Stashix.Auth.TokenHelper
  alias Stashix.Library.BookCover

  setup do
    thumbs = Path.join(System.tmp_dir!(), "unused-thumbs-#{System.unique_integer([:positive])}")
    File.mkdir_p!(thumbs)
    old = Application.get_env(:stashix, :thumbnail_dir)
    Application.put_env(:stashix, :thumbnail_dir, thumbs)

    on_exit(fn ->
      if old,
        do: Application.put_env(:stashix, :thumbnail_dir, old),
        else: Application.delete_env(:stashix, :thumbnail_dir)

      File.rm_rf!(thumbs)
    end)

    {:ok, lib} = Library.create_library(%{name: "Comics", root_path: thumbs})
    {:ok, book} = Library.create_book(%{title: "Saga 001", library_id: lib.id})
    old_time = System.os_time(:second) - 3600

    write = fn name, mtime ->
      path = Path.join(thumbs, name)
      File.write!(path, "12345")
      if mtime, do: File.touch!(path, mtime)
      path
    end

    used = write.("#{book.id}.jpg", old_time)
    Repo.insert!(%BookCover{book_id: book.id, path: used, source: :embedded, main: true})
    orphan = write.("#{Ecto.UUID.generate()}.jpg", old_time)
    # Just written: maybe a scan that hasn't saved its row yet.
    fresh = write.("#{Ecto.UUID.generate()}.jpg", nil)

    %{used: used, orphan: orphan, fresh: fresh}
  end

  test "only old files no cover points at are unused, and only they go",
       %{used: used, orphan: orphan, fresh: fresh} do
    assert Health.unused_thumbnails() == [{orphan, 5}]
    assert Health.remove_unused_thumbnails() == {1, 5}
    refute File.exists?(orphan)
    assert File.exists?(used) and File.exists?(fresh)
    assert Health.unused_thumbnails() == []
  end

  test "the cleanup page offers to remove them", %{conn: conn, orphan: orphan} do
    {:ok, admin} =
      Accounts.create_user(%{
        email: "thumbs@example.com",
        username: "thumbsadmin",
        password: "password1234",
        role: :admin
      })

    {:ok, access, refresh} = TokenHelper.generate_tokens(admin)
    conn = Plug.Test.init_test_session(conn, %{"guardian_default_token" => access, "guardian_refresh_token" => refresh})

    {:ok, view, _html} = live(conn, ~p"/admin/cleanup")
    assert has_element?(view, "#unused-thumbnails", "(1)")

    view |> element("#unused-thumbnails [phx-value-event=remove_unused_thumbnails]") |> render_click()
    render_click(view, "confirm_action", %{})

    refute File.exists?(orphan)
    assert has_element?(view, "#unused-thumbnails", "(0)")
    assert render(view) =~ "Removed 1 picture"
  end
end
