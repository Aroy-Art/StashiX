# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.SharesTest do
  use Stashix.DataCase, async: true

  alias Stashix.{Accounts, Library, Repo, Shares}
  alias Stashix.Library.Access
  alias Stashix.Shares.Share

  setup do
    {:ok, user} = Accounts.create_user(%{email: "sh@example.com", username: "sharer", password: "password1234"})
    {:ok, other} = Accounts.create_user(%{email: "ot@example.com", username: "other", password: "password1234"})

    {:ok, admin} =
      Accounts.create_user(%{email: "ad@example.com", username: "admin", password: "password1234", role: "admin"})

    {:ok, lib} = Library.create_library(%{name: "Books", root_path: "/tmp/share-books"})

    for u <- [user, other] do
      {:ok, _} =
        Library.set_library_permission(%{user_id: u.id, library_id: lib.id, can_read: true, can_download: true})
    end

    {:ok, book} = Library.create_book(%{title: "Dune", library_id: lib.id, type: "standalone"})
    {:ok, user} = Accounts.set_can_share(user, true)

    %{user: user, other: other, admin: admin, lib: lib, book: book}
  end

  test "users cannot share until an admin allows it", %{other: other, admin: admin, book: book} do
    refute other.can_share
    assert {:error, :forbidden} = Shares.create(other, Access.for_user(other), book)
    assert {:ok, _} = Shares.create(admin, Access.all(), book)
  end

  test "links with downloads need download permission; read-only ones don't", %{user: user, lib: lib, book: book} do
    {:ok, _} =
      Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true, can_download: false})

    access = Access.for_user(user)
    assert {:error, :forbidden} = Shares.create(user, access, book)
    assert {:ok, share} = Shares.create(user, access, book, allow_download: false)
    assert {:ok, _, %{downloadable: false, books: [%{title: "Dune"}]}} = Shares.fetch(Shares.token(share))
  end

  test "a guest sees only the shared books, downloading only when allowed", %{user: user, lib: lib, book: book} do
    {:ok, other} = Library.create_book(%{title: "Emma", library_id: lib.id, type: "standalone"})
    {:ok, share} = Shares.create(user, Access.for_user(user), book, allow_download: false)
    {:ok, share, content} = Shares.fetch(Shares.token(share))

    access = Shares.guest_access(share, content)
    assert [%{id: id}] = Repo.all(Access.books(access))
    assert id == book.id
    refute Access.can_download?(access, lib.id)
    refute other.id in Enum.map(Repo.all(Access.books(access)), & &1.id)

    token = Shares.token(share)
    assert Shares.granted_access([token], book.id)
    refute Shares.granted_access([token], other.id)
    refute Shares.granted_access(["nonsense"], book.id)
    assert Shares.grant([token], token) == [token]
  end

  test "links last 14 days by default, at most 90", %{user: user, book: book} do
    access = Access.for_user(user)
    {:ok, share} = Shares.create(user, access, book)
    assert DateTime.diff(share.expires_at, DateTime.utc_now(), :day) in 13..14

    today = Date.utc_today()
    {:ok, share} = Shares.create(user, access, book, expires_on: Date.add(today, 90))
    assert Date.diff(DateTime.to_date(share.expires_at), today) == 90

    assert {:error, :invalid_expiry} = Shares.create(user, access, book, expires_on: Date.add(today, 91))

    # The picked day ends at midnight in the maker's time zone (UTC+2 here).
    day = Date.add(Shares.local_today(120), 3)
    {:ok, share} = Shares.create(user, access, book, expires_on: day, utc_offset: 120)
    assert share.expires_at == DateTime.new!(day, ~T[21:59:59], "Etc/UTC")
    assert {:error, :invalid_expiry} = Shares.create(user, access, book, expires_on: today)
  end

  test "a token opens its share; a tampered one does not", %{user: user, book: book} do
    {:ok, share} = Shares.create(user, Access.for_user(user), book, expires_on: Date.add(Date.utc_today(), 7))
    token = Shares.token(share)

    assert {:ok, %Share{id: id}, %{kind: :book, title: "Dune"}} = Shares.fetch(token)
    assert id == share.id

    <<first, rest::binary>> = token
    tampered = <<if(first == ?A, do: ?B, else: ?A), rest::binary>>
    assert :error = Shares.fetch(tampered)
    assert :error = Shares.fetch("nonsense")
  end

  test "expired, revoked or no longer allowed links stop working; lost downloads make them read-only", %{
    user: user,
    lib: lib,
    book: book
  } do
    access = Access.for_user(user)

    {:ok, expired} = Shares.create(user, access, book)

    expired
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(), -1) |> DateTime.truncate(:second))
    |> Repo.update!()

    assert :error = Shares.fetch(Shares.token(expired))
    assert Shares.prune_expired() == 1

    {:ok, revoked} = Shares.create(user, access, book)
    assert {:ok, _} = Shares.revoke(user, revoked.id)
    assert :error = Shares.fetch(Shares.token(revoked))

    {:ok, share} = Shares.create(user, access, book)
    {:ok, _} = Accounts.set_can_share(user, false)
    assert :error = Shares.fetch(Shares.token(share))

    {:ok, user} = Accounts.set_can_share(user, true)
    assert {:ok, _, _} = Shares.fetch(Shares.token(share))

    {:ok, _} =
      Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true, can_download: false})

    assert {:ok, _, %{downloadable: false}} = Shares.fetch(Shares.token(share))

    {:ok, _} =
      Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: false, can_download: false})

    assert :error = Shares.fetch(Shares.token(share))
  end

  test "only the maker or an admin revokes", %{user: user, other: other, admin: admin, book: book} do
    {:ok, share} = Shares.create(user, Access.for_user(user), book)
    assert {:error, :not_found} = Shares.revoke(other, share.id)
    assert {:ok, _} = Shares.revoke(admin, share.id)
  end

  test "the maker or an admin turns downloads on or off; on needs download permission", %{
    user: user,
    other: other,
    admin: admin,
    lib: lib,
    book: book
  } do
    {:ok, share} = Shares.create(user, Access.for_user(user), book)
    assert {:error, :not_found} = Shares.set_allow_download(other, share.id, false)
    assert {:ok, %Share{allow_download: false}} = Shares.set_allow_download(user, share.id, false)
    assert {:ok, _, %{downloadable: false}} = Shares.fetch(Shares.token(share))
    assert {:ok, %Share{allow_download: true}} = Shares.set_allow_download(admin, share.id, true)

    {:ok, _} =
      Library.set_library_permission(%{user_id: user.id, library_id: lib.id, can_read: true, can_download: false})

    assert {:ok, %Share{allow_download: false}} = Shares.set_allow_download(user, share.id, false)
    assert {:error, :forbidden} = Shares.set_allow_download(admin, share.id, true)
  end

  test "lists active links with who made them", %{user: user, other: other, book: book} do
    {:ok, share} = Shares.create(user, Access.for_user(user), book)
    assert [%Share{user: %{username: "sharer"}, book: %{title: "Dune"}}] = Shares.list_active()
    assert [%Share{}] = Shares.list_for(user, book)
    assert [] = Shares.list_for(other, book)

    Shares.record_download(share)
    assert [%Share{download_count: 1, last_used_at: %DateTime{}}] = Shares.list_active()
  end

  test "a series link serves the series' visible books", %{user: user, lib: lib} do
    series = Repo.insert!(%Stashix.Library.Series{name: "Saga", library_id: lib.id, path: "/tmp/share-books/saga"})

    for n <- [2, 1] do
      {:ok, b} = Library.create_book(%{title: "Saga #{n}", issue_number: n, library_id: lib.id, series_id: series.id})
      Repo.insert!(%Stashix.Library.BookFile{book_id: b.id, path: "/tmp/share-books/saga/#{n}.cbz", format: :cbz})
    end

    {:ok, share} = Shares.create(user, Access.for_user(user), series)
    assert [%Share{}] = Shares.list_for(user, series)

    assert {:ok, _, %{kind: :series, title: "Saga", files: files}} = Shares.fetch(Shares.token(share))
    assert Enum.map(files, & &1.book.title) == ["Saga 1", "Saga 2"]
    assert [%Share{series: %{name: "Saga"}, book: nil}] = Shares.list_active()
  end
end
