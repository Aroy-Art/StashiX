# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Shares do
  @moduledoc """
  Share links: a user hands someone without an account a link to download one
  book or a whole series, for a limited time: to the end of a day they pick,
  14 days away unless they change it, at most 90.

  Who may make them: admins, and users an admin gave `can_share`. A share
  also needs `can_download` on the library, so a link never hands out more
  than its maker could fetch. Both are checked again on every use: taking
  `can_share` or the download permission away, hiding or deleting the book or
  series, or deleting the user ends their links at once. A series link serves
  the issues its maker can see at the time it is opened.

  The token in a link is the share's id plus an HMAC of it under the
  endpoint's secret, so nothing secret is stored and a link can be shown
  again. Changing `SECRET_KEY_BASE` ends every link.
  """

  import Ecto.Query

  alias Stashix.{Library, Repo}
  alias Stashix.Accounts.User
  alias Stashix.Library.{Access, Book, BookFile, Series}
  alias Stashix.Shares.Share

  @default_days 14
  @max_days 90
  @salt "stashix book share"

  def default_days, do: @default_days

  def max_days, do: @max_days

  @doc "Whether the user may make share links at all."
  def allowed?(%User{role: :admin}), do: true
  def allowed?(%User{can_share: can_share}), do: can_share == true
  def allowed?(_), do: false

  @doc "Whether the user may share this book or series."
  def can_share?(user, %Access{} = access, %{library_id: library_id}),
    do: allowed?(user) and Access.can_download?(access, library_id)

  @doc """
  Makes a link to a book or series. With `expires_on` it lasts until the end
  of that day (23:59:59) in the maker's time zone, given as `utc_offset` in
  minutes; the day must be 1 to #{@max_days} days after their today. Without
  it the link lasts #{@default_days} days from now.
  """
  def create(%User{} = user, %Access{} = access, item, expires_on \\ nil, utc_offset \\ 0) do
    utc_offset = utc_offset |> max(-14 * 60) |> min(14 * 60)

    expires_at =
      if expires_on do
        days = Date.diff(expires_on, local_today(utc_offset))

        if days in 1..@max_days//1 do
          expires_on
          |> DateTime.new!(~T[23:59:59], "Etc/UTC")
          |> DateTime.add(-utc_offset, :minute)
        end
      else
        DateTime.add(now(), @default_days, :day)
      end

    cond do
      is_nil(expires_at) ->
        {:error, :invalid_expiry}

      not can_share?(user, access, item) ->
        {:error, :forbidden}

      true ->
        %Share{user_id: user.id, expires_at: expires_at}
        |> put_item(item)
        |> Repo.insert()
    end
  end

  @doc "Today, for someone `utc_offset` minutes off UTC."
  def local_today(utc_offset \\ 0), do: DateTime.utc_now() |> DateTime.add(utc_offset, :minute) |> DateTime.to_date()

  defp put_item(share, %Book{id: id}), do: %{share | book_id: id}
  defp put_item(share, %Series{id: id}), do: %{share | series_id: id}

  @doc "The user's links to a book or series that are still good, newest first."
  def list_for(%User{id: user_id}, item) do
    from(s in active(), where: s.user_id == ^user_id, order_by: [desc: s.inserted_at])
    |> where_item(item)
    |> Repo.all()
  end

  defp where_item(query, %Book{id: id}), do: where(query, [s], s.book_id == ^id)
  defp where_item(query, %Series{id: id}), do: where(query, [s], s.series_id == ^id)

  @doc "Every link still good, soonest to expire first, with what it shares and who made it."
  def list_active do
    from(s in active(), order_by: [asc: s.expires_at], preload: [:user, :series, book: :series])
    |> Repo.all()
  end

  @doc "Ends a link. Admins may end anyone's; others only their own."
  def revoke(%User{} = user, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Share{} = share <- Repo.get(Share, id),
         true <- user.role == :admin or share.user_id == user.id do
      Repo.delete(share)
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  What a token opens, when the link is still good:

      {:ok, share, %{kind: :book | :series, title: _, subtitle: _, year: _,
                     cover_path: _ | nil, files: [%BookFile{book: %Book{}}]}}

  Files are in reading order for a series. `:error` when the link is unknown,
  expired or its maker may no longer share it.
  """
  def fetch(token) do
    with {:ok, id} <- verify(token),
         %Share{} = share <- Repo.one(from s in active(), where: s.id == ^id, preload: :user),
         true <- allowed?(share.user),
         %{} = content <- content(share, Access.for_user(share.user)) do
      {:ok, share, content}
    else
      _ -> :error
    end
  end

  defp content(%Share{book_id: book_id}, access) when not is_nil(book_id) do
    book = Repo.one(from b in Access.books(access), where: b.id == ^book_id and is_nil(b.deleted_at))

    if book && Access.can_download?(access, book.library_id) do
      files = from(f in BookFile, where: is_nil(f.deleted_at), order_by: [asc: f.format])
      book = Repo.preload(book, [:series, :cover, files: files])

      %{
        kind: :book,
        title: book.title,
        subtitle: book.series && series_line(book),
        year: book.year,
        cover_path: book.cover && book.cover.path,
        files: Enum.map(book.files, &%{&1 | book: book})
      }
    end
  end

  defp content(%Share{series_id: series_id}, access) do
    series = Repo.one(from s in Access.series(access), where: s.id == ^series_id)

    if series && Access.can_download?(access, series.library_id) do
      %{
        kind: :series,
        title: series.name,
        subtitle: nil,
        year: series.start_year,
        cover_path: Library.get_series_cover(access, series.id),
        files: Library.series_files(access, series.id)
      }
    end
  end

  defp series_line(%Book{series: series, issue_number: nil}), do: series.name

  defp series_line(%Book{series: series, issue_number: n}),
    do: "#{series.name} ##{Stashix.Formatters.format_issue_number(n)}"

  @doc "Counts a download through the link."
  def record_download(%Share{id: id}) do
    from(s in Share, where: s.id == ^id)
    |> Repo.update_all(inc: [download_count: 1], set: [last_used_at: now()])

    :ok
  end

  @doc "Deletes expired links; returns how many."
  def prune_expired do
    {count, _} = Repo.delete_all(from s in Share, where: s.expires_at <= ^now())
    count
  end

  defp active, do: from(s in Share, where: s.expires_at > ^now())

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  # Tokens -------------------------------------------------------------------

  @doc "The token for a share's link."
  def token(%Share{id: id}) do
    {:ok, raw} = Ecto.UUID.dump(id)
    Base.url_encode64(raw <> mac(raw), padding: false)
  end

  defp verify(token) when is_binary(token) do
    with {:ok, <<raw::binary-16, mac::binary-16>>} <- Base.url_decode64(token, padding: false),
         true <- Plug.Crypto.secure_compare(mac, mac(raw)) do
      Ecto.UUID.load(raw)
    else
      _ -> :error
    end
  end

  defp verify(_), do: :error

  defp mac(raw), do: :crypto.mac(:hmac, :sha256, key(), raw) |> binary_part(0, 16)

  defp key do
    StashixWeb.Endpoint.config(:secret_key_base)
    |> Plug.Crypto.KeyGenerator.generate(@salt, cache: Plug.Crypto.Keys)
  end
end
