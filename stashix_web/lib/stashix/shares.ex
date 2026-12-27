# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Shares do
  @moduledoc """
  Share links: a user hands someone without an account a link to read, and
  unless they turn it off download, one book or a whole series, for a limited
  time: to the end of a day they pick, 14 days away unless they change it, at
  most 90.

  Who may make them: admins, and users an admin gave `can_share`. A link that
  allows downloads also needs `can_download` on the library, so a link never
  hands out more than its maker could fetch. This is checked again on every
  use: taking `can_share` away, hiding or deleting the book or series, or
  deleting the user ends their links at once; taking the download permission
  away leaves them read-only. A series link serves the issues its maker can
  see at the time it is opened.

  Reading goes through the normal readers as a guest (see `guest_access/2`
  and `StashixWeb.Live.Hooks`): nothing is saved, and the guest sees only the
  shared books. Opening a link's reader stores its token in the browser's
  session (`grant/2`), which the book media endpoints accept. Note that a
  read-only link still hands the reader the file for PDF and e-book formats;
  hiding the download keeps honest people honest, nothing more.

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

  @doc "Whether the user may share this book or series (to read; downloads need `can_share_downloads?/2`)."
  def can_share?(user, %Access{}, %{library_id: _}), do: allowed?(user)

  @doc "Whether the user's links to this item may offer downloads."
  def can_share_downloads?(%Access{} = access, %{library_id: library_id}),
    do: Access.can_download?(access, library_id)

  @doc """
  Makes a link to a book or series. Options:

    * `:expires_on` — the link lasts until the end of that day (23:59:59) in
      the maker's time zone; it must be 1 to #{@max_days} days after their
      today. Without it the link lasts #{@default_days} days from now.
    * `:utc_offset` — the maker's offset from UTC, in minutes (default 0)
    * `:allow_download` — offer downloads as well as the reader (default
      true; needs download permission)
  """
  def create(%User{} = user, %Access{} = access, item, opts \\ []) do
    expires_on = opts[:expires_on]
    utc_offset = (opts[:utc_offset] || 0) |> max(-14 * 60) |> min(14 * 60)
    allow_download = Keyword.get(opts, :allow_download, true) == true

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

      not can_share?(user, access, item) or (allow_download and not can_share_downloads?(access, item)) ->
        {:error, :forbidden}

      true ->
        %Share{user_id: user.id, expires_at: expires_at, allow_download: allow_download}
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
  Turns downloads on or off for a link that is still good. Admins may change
  anyone's; others only their own. Turning them on needs the link's maker to
  have download permission on the library, as when the link was made.
  """
  def set_allow_download(%User{} = user, id, allow) when is_boolean(allow) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Share{} = share <- Repo.one(from s in active(), where: s.id == ^id, preload: [:user, :book, :series]),
         true <- user.role == :admin or share.user_id == user.id do
      if allow and not can_share_downloads?(Access.for_user(share.user), share.book || share.series) do
        {:error, :forbidden}
      else
        share |> Ecto.Changeset.change(allow_download: allow) |> Repo.update()
      end
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  What a token opens, when the link is still good:

      {:ok, share, %{kind: :book | :series, title: _, subtitle: _, year: _,
                     cover_path: _ | nil, downloadable: boolean,
                     books: [%Book{files: [...]}],
                     files: [%BookFile{book: %Book{}}]}}

  Books and files are in reading order for a series. `downloadable` is false
  when the link is read-only or its maker can no longer download. `:error`
  when the link is unknown, expired or its maker may no longer share it.
  """
  def fetch(token) do
    with {:ok, id} <- verify(token),
         %Share{} = share <- Repo.one(from s in active(), where: s.id == ^id, preload: :user),
         true <- allowed?(share.user),
         access = Access.for_user(share.user),
         %{} = content <- content(share, access) do
      downloadable =
        share.allow_download and Enum.all?(content.books, &Access.can_download?(access, &1.library_id))

      {:ok, share, Map.put(content, :downloadable, downloadable)}
    else
      _ -> :error
    end
  end

  defp content(%Share{book_id: book_id}, access) when not is_nil(book_id) do
    book = Repo.one(from b in Access.books(access), where: b.id == ^book_id and is_nil(b.deleted_at))

    if book do
      files = from(f in BookFile, where: is_nil(f.deleted_at), order_by: [asc: f.format])
      book = Repo.preload(book, [:series, :cover, files: files])

      %{
        kind: :book,
        title: book.title,
        subtitle: book.series && series_line(book),
        year: book.year,
        cover_path: book.cover && book.cover.path,
        books: [book],
        files: Enum.map(book.files, &%{&1 | book: book})
      }
    end
  end

  defp content(%Share{series_id: series_id}, access) do
    series = Repo.one(from s in Access.series(access), where: s.id == ^series_id)

    if series do
      files = Library.series_files(access, series.id)

      %{
        kind: :series,
        title: series.name,
        subtitle: nil,
        year: series.start_year,
        cover_path: Library.get_series_cover(access, series.id),
        # The books with a file, in reading order.
        books: files |> Enum.map(& &1.book) |> Enum.uniq_by(& &1.id),
        files: files
      }
    end
  end

  defp series_line(%Book{series: series, issue_number: nil}), do: series.name

  defp series_line(%Book{series: series, issue_number: n}),
    do: "#{series.name} ##{Stashix.Formatters.format_issue_number(n)}"

  @doc """
  What a guest reading through the link may see: the maker's access, limited
  to the shared books, downloads only when the link offers them.
  """
  def guest_access(%Share{user: user}, %{books: books, downloadable: downloadable}) do
    downloads = if downloadable, do: books |> Enum.map(& &1.library_id) |> Enum.uniq(), else: []
    user |> Access.for_user() |> Access.only_books(Enum.map(books, & &1.id), downloads)
  end

  @doc "The stand-in user for a guest reading through a share link; never stored."
  def guest_user, do: %User{id: nil, username: "guest", role: :user, reader_settings: %{}, ui_settings: %{}}

  @grants_kept 20

  @doc """
  Session grants: the tokens of links this browser opened the reader of.
  `grant/2` adds one to a session's list (newest first, a few kept).
  """
  def grant(grants, token), do: [token | List.delete(List.wrap(grants), token)] |> Enum.take(@grants_kept)

  @doc """
  A guest's access to a book through the session's grants, or nil: the first
  granted link still good that shares the book.
  """
  def granted_access(grants, book_id) do
    Enum.find_value(List.wrap(grants), fn token ->
      with true <- is_binary(token),
           {:ok, share, content} <- fetch(token),
           true <- Enum.any?(content.books, &(&1.id == book_id)) do
        guest_access(share, content)
      else
        _ -> nil
      end
    end)
  end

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
