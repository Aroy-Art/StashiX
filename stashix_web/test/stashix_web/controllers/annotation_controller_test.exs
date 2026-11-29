# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.AnnotationControllerTest do
  use StashixWeb.ConnCase, async: false

  alias Stashix.{Accounts, Annotations, Library}
  alias Stashix.Auth.TokenHelper
  alias Stashix.Library.Access

  setup %{conn: conn} do
    {:ok, user} = Accounts.create_user(%{email: "x@example.com", username: "exporter", password: "password1234"})
    {:ok, other} = Accounts.create_user(%{email: "y@example.com", username: "someone", password: "password1234"})
    {:ok, access, refresh} = TokenHelper.generate_tokens(user)
    conn = Plug.Test.init_test_session(conn, %{"guardian_default_token" => access, "guardian_refresh_token" => refresh})
    {:ok, lib} = Library.create_library(%{name: "Books", root_path: "/tmp/annot"})
    {:ok, _} = Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true})
    {:ok, book} = Library.create_book(%{title: "Moby: Dick?", library_id: lib.id})

    locator = %{"type" => "epub", "cfi" => "epubcfi(/6/4!/4/2,/1:0,/1:4)"}

    {:ok, _} =
      Annotations.create(Access.all(), user.id, book, %{
        "kind" => "highlight",
        "color" => "yellow",
        "locator" => locator,
        "text" => "Call",
        "note" => "mine"
      })

    {:ok, _} =
      Annotations.create(Access.all(), other.id, book, %{
        "kind" => "highlight",
        "color" => "yellow",
        "locator" => locator,
        "text" => "theirs"
      })

    %{conn: conn, book: book, other: other}
  end

  test "Markdown export has only the user's own", %{conn: conn, book: book} do
    conn = get(conn, ~p"/api/books/#{book.id}/annotations/export")
    body = response(conn, 200)
    assert body =~ "> Call\n\nmine"
    refute body =~ "theirs"
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ ~s(filename="Moby Dick annotations.md")
  end

  test "JSON export", %{conn: conn, book: book} do
    assert %{"book" => %{"title" => "Moby: Dick?"}, "annotations" => [%{"text" => "Call", "note" => "mine"}]} =
             conn |> get(~p"/api/books/#{book.id}/annotations/export?format=json") |> json_response(200)
  end

  test "another user's preview is not found", %{conn: conn, book: book, other: other} do
    [theirs] = Annotations.list(other.id, book.id)
    assert conn |> get(~p"/api/annotations/#{theirs.id}/preview") |> json_response(404)
    assert conn |> get(~p"/api/annotations/#{theirs.id}/region") |> json_response(404)
    assert conn |> get(~p"/api/annotations/not-a-uuid/preview") |> json_response(404)
  end

  test "export of everything has every book's, only the user's own", %{conn: conn} do
    {:ok, lib} = Library.create_library(%{name: "Hidden", root_path: "/tmp/annot-hidden"})
    {:ok, hidden} = Library.create_book(%{title: "Secret", library_id: lib.id})
    [me | _] = Stashix.Repo.all(Stashix.Accounts.User) |> Enum.filter(&(&1.username == "exporter"))

    {:ok, _} =
      Annotations.create(Access.all(), me.id, hidden, %{
        "kind" => "bookmark",
        "locator" => %{"type" => "epub", "cfi" => "epubcfi(/6/2!/4)"}
      })

    conn2 = get(conn, ~p"/api/annotations/export")
    body = response(conn2, 200)
    assert body =~ "# Moby: Dick?"
    assert body =~ "> Call\n\nmine"
    refute body =~ "theirs"
    refute body =~ "Secret"
    assert [disposition] = get_resp_header(conn2, "content-disposition")
    assert disposition =~ ~s(filename="StashiX annotations.md")

    assert %{"books" => [%{"book" => %{"title" => "Moby: Dick?"}, "annotations" => [%{"note" => "mine"}]}]} =
             conn |> get(~p"/api/annotations/export?format=json") |> json_response(200)
  end

  test "a region whose page cannot be read falls back to its preview", %{conn: conn, book: book} do
    dir = Path.join(System.tmp_dir!(), "annot-region-#{System.unique_integer([:positive])}")
    Application.put_env(:stashix, :annotation_dir, dir)
    on_exit(fn -> Application.delete_env(:stashix, :annotation_dir) && File.rm_rf(dir) end)

    [me] = Stashix.Repo.all(Stashix.Accounts.User) |> Enum.filter(&(&1.username == "exporter"))

    {:ok, a} =
      Annotations.create(Access.all(), me.id, book, %{
        "kind" => "highlight",
        "color" => "pink",
        "locator" => %{"type" => "image", "page" => 0, "rect" => [0.1, 0.1, 0.2, 0.2]}
      })

    # No book file: no full cut, and no preview either yet.
    assert conn |> get(~p"/api/annotations/#{a.id}/region") |> json_response(404)

    File.mkdir_p!(dir)
    Image.new!(10, 10) |> Image.write!(Path.join(dir, "#{a.id}.jpg"))
    Stashix.Repo.update!(Ecto.Changeset.change(a, preview: "#{a.id}.jpg"))
    conn = get(conn, ~p"/api/annotations/#{a.id}/region")
    assert response(conn, 200)
    assert ["image/jpeg"] = get_resp_header(conn, "content-type")
  end
end
