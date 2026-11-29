# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.AnnotationsTest do
  use Stashix.DataCase, async: false

  alias Stashix.{Accounts, Annotations, Library}
  alias Stashix.Library.{Access, BookFile, Locator}

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp} do
    Application.put_env(:stashix, :annotation_dir, Path.join(tmp, "annotations"))
    on_exit(fn -> Application.delete_env(:stashix, :annotation_dir) end)

    {:ok, user} = Accounts.create_user(%{email: "a@example.com", username: "annotator", password: "password1234"})
    {:ok, other} = Accounts.create_user(%{email: "b@example.com", username: "other", password: "password1234"})
    {:ok, lib} = Library.create_library(%{name: "Comics", root_path: tmp})
    {:ok, book} = Library.create_book(%{title: "Saga 001", library_id: lib.id, page_count: 1})

    page = Image.new!(200, 100, color: :blue) |> Image.write!(:memory, suffix: ".jpg")
    path = Path.join(tmp, "Saga 001.cbz")
    {:ok, _} = :zip.create(String.to_charlist(path), [{~c"001.jpg", page}])
    file = Repo.insert!(%BookFile{book_id: book.id, path: path, format: :cbz, file_size: 1, content_kind: :images})

    %{user: user, other: other, book: book, book_file: file, access: Access.all()}
  end

  test "a text highlight, listed in book order, changed and deleted", %{
    user: user,
    other: other,
    book: book,
    access: access
  } do
    params = fn cfi, p ->
      %{
        "kind" => "highlight",
        "color" => "yellow",
        "locator" => %{"type" => "epub", "cfi" => cfi, "evil" => true},
        "progression" => p,
        "text" => "Call me Ishmael."
      }
    end

    {:ok, later} = Annotations.create(access, user.id, book, params.("epubcfi(/6/8!/4/2,/1:0,/1:16)", 0.6))
    {:ok, early} = Annotations.create(access, user.id, book, params.("epubcfi(/6/4!/4/2,/1:0,/1:16)", 0.1))
    assert later.locator == %{"type" => "epub", "cfi" => "epubcfi(/6/8!/4/2,/1:0,/1:16)"}

    assert [%{id: id1}, %{id: id2}] = Annotations.list(user.id, book.id)
    assert {id1, id2} == {early.id, later.id}
    assert Annotations.list(other.id, book.id) == []

    assert {:error, :not_found} = Annotations.update(other.id, early.id, %{"note" => "mine now"})
    {:ok, a} = Annotations.update(user.id, early.id, %{"note" => "Opening line", "color" => "pink", "text" => "x"})
    assert {a.note, a.color, a.text} == {"Opening line", "pink", "Call me Ishmael."}
    assert {:error, %Ecto.Changeset{}} = Annotations.update(user.id, early.id, %{"color" => "plaid"})

    assert {:error, :not_found} = Annotations.delete(other.id, early.id)
    assert {:ok, _} = Annotations.delete(user.id, early.id)
    assert Annotations.count(user.id, book.id) == 1
  end

  test "an image region keeps a cropped picture of the area", ctx do
    %{user: user, book: book, book_file: file, access: access} = ctx
    locator = %{"type" => "image", "page" => 0, "rect" => [0.25, 0.5, 0.5, 0.5]}

    {:ok, a} =
      Annotations.create(
        access,
        user.id,
        book,
        %{"kind" => "highlight", "color" => "green", "locator" => locator},
        file
      )

    assert a.preview == "#{a.id}.jpg"
    assert {:ok, img} = Image.open(Annotations.preview_path(a))
    assert {100, 50, _} = Image.shape(img)

    {:ok, _} = Annotations.delete(user.id, a.id)
    refute File.exists?(Annotations.preview_path(a))
  end

  test "a region's full-size cut comes from the page, is kept, and goes with it", %{tmp_dir: tmp} = ctx do
    %{user: user, access: access} = ctx
    tmp = Path.join(tmp, "big")
    File.mkdir_p!(tmp)
    {:ok, lib} = Library.create_library(%{name: "Big", root_path: tmp})
    {:ok, book} = Library.create_book(%{title: "Big 001", library_id: lib.id, page_count: 1})
    page = Image.new!(1000, 3000, color: :red) |> Image.write!(:memory, suffix: ".jpg")
    path = Path.join(tmp, "Big 001.cbz")
    {:ok, _} = :zip.create(String.to_charlist(path), [{~c"001.jpg", page}])
    file = Repo.insert!(%BookFile{book_id: book.id, path: path, format: :cbz, file_size: 1, content_kind: :images})
    locator = %{"type" => "image", "page" => 0, "rect" => [0.0, 0.0, 0.5, 1.0]}

    {:ok, a} =
      Annotations.create(access, user.id, book, %{"kind" => "note", "locator" => locator, "note" => "tall"}, file)

    # The preview is a thumbnail; the full cut keeps the page's pixels.
    assert {100, 600, _} = Image.shape(Image.open!(Annotations.preview_path(a)))
    full = Annotations.region_path(a)
    assert {500, 3000, _} = Image.shape(Image.open!(full))

    # Kept: a second ask does not need the book file.
    File.rm!(path)
    assert Annotations.region_path(a) == full

    {:ok, _} = Annotations.delete(user.id, a.id)
    refute File.exists?(full)
    assert Annotations.region_path(%{a | id: Ecto.UUID.generate()}) == nil
    assert Annotations.region_path(%{a | locator: %{"type" => "epub", "cfi" => "x"}}) == nil
  end

  test "a book the user can't see takes no annotations", %{user: user, book: book} do
    params = %{"kind" => "bookmark", "locator" => %{"type" => "image", "page" => 0}}
    assert {:error, :not_found} = Annotations.create(Access.for_user(user), user.id, book, params)
    assert {:error, :bad_locator} = Annotations.create(Access.all(), user.id, book, Map.put(params, "locator", %{}))
  end

  test "export as Markdown and JSON", %{user: user, book: book, access: access} do
    {:ok, _} =
      Annotations.create(access, user.id, book, %{
        "kind" => "note",
        "locator" => %{"type" => "pdf", "page" => 4, "rects" => [[0.1, 0.1, 0.5, 0.02]]},
        "text" => "line one\nline two",
        "note" => "Remember this"
      })

    {:ok, _} =
      Annotations.create(access, user.id, book, %{"kind" => "bookmark", "locator" => %{"type" => "image", "page" => 0}})

    md = Annotations.to_markdown(book, Annotations.list(user.id, book.id))
    assert md =~ "# Saga 001"
    assert md =~ "## Note — page 5\n\n> line one\n> line two\n\nRemember this"
    assert md =~ "## Bookmark — page 1"

    assert %{book: %{title: "Saga 001"}, annotations: [_, _]} =
             Annotations.to_export(book, Annotations.list(user.id, book.id))
  end

  test "locator rects are clamped to the page" do
    assert Locator.rect([0.9, -0.2, 0.5, 0.5]) == [0.9, 0.0, 0.1, 0.5]
    assert Locator.rect([0.5, 0.5, 0, 0.2]) == nil

    assert Locator.from_params(%{"type" => "pdf", "page" => 1, "rects" => [[0, 0, 1, 1], "x"]}) == %{
             "type" => "pdf",
             "page" => 1
           }
  end

  test "overview groups by book, newest first, filtered by kind and words", %{user: user, other: other, book: saga} do
    {:ok, lib} = Library.create_library(%{name: "Books", root_path: "/tmp/overview"})
    {:ok, dune} = Library.create_book(%{title: "Dune", library_id: lib.id})
    {:ok, gone} = Library.create_book(%{title: "Gone", library_id: lib.id})
    Repo.update!(Ecto.Changeset.change(gone, deleted_at: NaiveDateTime.utc_now(:second)))
    epub = fn cfi -> %{"type" => "epub", "cfi" => "epubcfi(#{cfi})"} end
    page = %{"type" => "image", "page" => 0}

    make = fn u, book, attrs ->
      {:ok, a} = Annotations.create(Access.all(), u.id, book, attrs)
      a
    end

    make.(user, saga, %{"kind" => "note", "locator" => page, "note" => "Lovely splash page"})

    make.(user, dune, %{
      "kind" => "highlight",
      "color" => "green",
      "locator" => epub.("/6/4!/4"),
      "progression" => 0.5,
      "text" => "Fear is the mind-killer"
    })

    make.(user, dune, %{"kind" => "bookmark", "locator" => epub.("/6/2!/4"), "progression" => 0.1})
    make.(user, gone, %{"kind" => "bookmark", "locator" => epub.("/6/2!/4")})
    make.(other, dune, %{"kind" => "highlight", "color" => "pink", "locator" => epub.("/6/4!/4"), "text" => "theirs"})

    # Dune got its last annotation most recently.
    Repo.update_all(Stashix.Library.Annotation, set: [updated_at: ~U[2026-01-01 00:00:00Z]])
    [dune_hl] = Annotations.overview(user.id, Access.all(), kind: :highlight) |> hd() |> elem(1)
    Repo.update!(Ecto.Changeset.change(dune_hl, updated_at: ~U[2026-02-01 00:00:00Z]))

    assert [{%{id: d}, [%{kind: :bookmark}, %{kind: :highlight}]}, {%{id: s}, [%{kind: :note}]}] =
             Annotations.overview(user.id, Access.all())

    assert {d, s} == {dune.id, saga.id}
    assert [{%{id: ^s}, [_]}] = Annotations.overview(user.id, Access.all(), kind: :note)
    assert [{%{id: ^d}, [%{kind: :highlight}]}] = Annotations.overview(user.id, Access.all(), q: "mind FEAR")
    assert [{%{id: ^s}, _}] = Annotations.overview(user.id, Access.all(), q: "splash")
    assert [{%{id: ^d}, [_, _]}] = Annotations.overview(user.id, Access.all(), q: "dune")
    assert [] = Annotations.overview(user.id, Access.all(), q: "100%")
    assert [] = Annotations.overview(user.id, Access.narrow(Access.all(), []))
  end

  test "a named bookmark exports under its name", %{user: user, book: book} do
    {:ok, _} =
      Annotations.create(Access.all(), user.id, book, %{
        "kind" => "bookmark",
        "locator" => %{"type" => "image", "page" => 2},
        "note" => "The big fight"
      })

    md = Annotations.to_markdown(book, Annotations.list(user.id, book.id))
    assert md =~ "## Bookmark: The big fight — page 3\n"
    refute md =~ "\n\nThe big fight"
  end
end
