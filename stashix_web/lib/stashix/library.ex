# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Library do
  import Ecto.Query

  # Pushes from a series skip issues that lock the field (`Stashix.Metadata.Locks`).
  defmacrop not_locked(book, field) do
    quote do: not fragment("? = ANY(?)", ^unquote(field), unquote(book).locked_fields)
  end

  # Text search on books: full-text on `search_vec` with every word a prefix
  # ("seaw" finds "Seaworthiness"), or trigram word similarity on the title for
  # partial words that stemming breaks ("seaworthin") and typos.
  defmacrop text_match(book, q) do
    quote do
      fragment(
        "(search_vec @@ to_tsquery('english', ?) OR ? <% ?)",
        ^prefix_tsquery(unquote(q)),
        ^unquote(q),
        unquote(book).title
      )
    end
  end

  defmacrop text_rank(book, q) do
    quote do
      fragment(
        "ts_rank(search_vec, to_tsquery('english', ?)) + word_similarity(?, ?)",
        ^prefix_tsquery(unquote(q)),
        ^unquote(q),
        unquote(book).title
      )
    end
  end

  alias Stashix.Repo

  alias Stashix.Library.{
    Access,
    Library,
    Book,
    BookFile,
    Series,
    BookCover,
    LibraryPermission,
    ReadingProgress,
    Publisher,
    SeriesAlternativeName,
    SeriesCover,
    SeriesExternalId,
    SummaryCache
  }

  alias Stashix.Metadata.MatchReview

  def list_libraries(user) do
    if user.role == :admin do
      Repo.all(Library)
    else
      from(l in Library,
        join: p in LibraryPermission,
        on: p.library_id == l.id and p.user_id == ^user.id and p.can_read == true
      )
      |> Repo.all()
    end
  end

  def get_library!(id), do: Repo.get!(Library, id)

  @doc "Library by id, raising `Ecto.NoResultsError` unless `access` can read it."
  def get_readable_library!(access, id) do
    case Access.library_ids(access) do
      :all -> Repo.get!(Library, id)
      ids -> Repo.get!(from(l in Library, where: l.id in ^ids), id)
    end
  end

  defp access!(opts), do: Keyword.fetch!(opts, :access)

  def create_library(attrs) do
    %Library{}
    |> Library.changeset(attrs)
    |> validate_calibre_overlap()
    |> Repo.insert()
    |> tap(fn _ -> forget_library_kinds() end)
  end

  def update_library(library, attrs) do
    library
    |> Library.changeset(attrs)
    |> validate_calibre_overlap()
    |> Repo.update()
    |> tap(fn _ -> forget_library_kinds() end)
  end

  defp validate_calibre_overlap(changeset) do
    path = Ecto.Changeset.get_field(changeset, :root_path)
    source = Ecto.Changeset.get_field(changeset, :source)

    case path && Stashix.Calibre.overlapping(path, source, changeset.data.id) do
      nil -> changeset
      false -> changeset
      other -> Ecto.Changeset.add_error(changeset, :root_path, "overlaps the library %{name}", name: other.name)
    end
  end

  def list_books(library_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)
    sort = Keyword.get(opts, :sort, "title_asc")
    type = Keyword.get(opts, :type)
    series_id = Keyword.get(opts, :series_id)

    query =
      from b in Access.books(access!(opts)),
        where: b.library_id == ^library_id and is_nil(b.deleted_at),
        preload: [:cover, :series],
        limit: ^limit,
        offset: ^offset

    query =
      if type do
        where(query, [b], b.type == ^type)
      else
        query
      end

    query =
      if series_id do
        where(query, [b], b.series_id == ^series_id)
      else
        query
      end

    books = query |> order_books(sort) |> Repo.all()
    books |> populate_source_formats() |> put_series_volume_counts(access!(opts))
  end

  # Sets `series_volume_counts` so issue cards can label the book like the
  # series page does (see `Formatters.book_number_label/2`).
  defp put_series_volume_counts(books, access) do
    series_ids = books |> Enum.map(& &1.series_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    counts =
      if series_ids == [] do
        %{}
      else
        from(b in Access.books(access),
          where: b.series_id in ^series_ids and is_nil(b.deleted_at),
          group_by: [b.series_id, b.volume],
          select: {b.series_id, b.volume, count(b.id)}
        )
        |> Repo.all()
        |> Enum.group_by(&elem(&1, 0), fn {_, volume, n} -> {volume, n} end)
        |> Map.new(fn {series_id, pairs} -> {series_id, Map.new(pairs)} end)
      end

    Enum.map(books, &%{&1 | series_volume_counts: Map.get(counts, &1.series_id)})
  end

  defp populate_source_formats([]), do: []

  defp populate_source_formats(books) do
    book_ids = Enum.map(books, & &1.id)

    formats =
      from(bf in BookFile,
        where: bf.book_id in ^book_ids and is_nil(bf.deleted_at),
        select: {bf.book_id, bf.source_format}
      )
      |> Repo.all()
      |> Map.new()

    Enum.map(books, fn b -> %{b | source_format: Map.get(formats, b.id)} end)
  end

  def get_book!(id), do: Repo.get!(Book, id)

  @doc "Book by id, raising `Ecto.NoResultsError` unless `access` can see it."
  def get_book!(access, id), do: Repo.get!(Access.books(access), id)

  def get_book_with_series(access, id) do
    files_query = from(bf in BookFile, where: is_nil(bf.deleted_at), order_by: [asc: bf.format])

    get_book!(access, id)
    |> Repo.preload([:series, :cover, :publishers, files: files_query])
  end

  @doc "Book with all MetronInfo detail associations, for the book page's details panel."
  def get_book_details(access, id) do
    get_book!(access, id)
    |> Repo.preload([
      :imprint,
      :external_ids,
      :genres,
      :tags,
      :characters,
      :teams,
      :locations,
      :universes,
      :reprints,
      :prices,
      :urls,
      stories: from(s in Stashix.Library.BookStory, order_by: s.inserted_at),
      story_arcs: from(a in Stashix.Library.BookStoryArc, order_by: a.name),
      credits: [:creator]
    ])
  end

  @doc """
  Series-level details: the series' own extra fields plus the most frequent
  creators, characters, teams, story arcs, genres, tags, locations and
  universes across its live books.
  """
  def series_details(access, series_id, limit \\ 20) do
    series = get_series!(access, series_id) |> Repo.preload([:external_ids, :alternative_names])

    book_ids =
      from(b in Access.books(access), where: b.series_id == ^series_id and is_nil(b.deleted_at), select: b.id)

    top = fn schema ->
      from(r in schema,
        where: r.book_id in subquery(book_ids),
        group_by: r.name,
        select: {r.name, count(r.id)},
        order_by: [desc: count(r.id), asc: r.name],
        limit: ^limit
      )
      |> Repo.all()
    end

    creators =
      from(c in Stashix.Library.BookCredit,
        join: cr in assoc(c, :creator),
        where: c.book_id in subquery(book_ids),
        group_by: [cr.name, c.role, cr.id],
        select: {cr.name, c.role, count(c.id), cr.id}
      )
      |> Repo.all()

    %{
      series: series,
      creators: creators,
      characters: top.(Stashix.Library.BookCharacter),
      teams: top.(Stashix.Library.BookTeam),
      arcs: top.(Stashix.Library.BookStoryArc),
      genres: top.(Stashix.Library.BookGenre),
      tags: top.(Stashix.Library.BookTag),
      locations: top.(Stashix.Library.BookLocation),
      universes: top.(Stashix.Library.BookUniverse)
    }
  end

  def get_adjacent_books(_access, %{series_id: nil}), do: {nil, nil}

  def get_adjacent_books(access, %{id: id, series_id: series_id} = book) do
    siblings =
      from(b in Access.books(access),
        left_join: c in BookCover,
        on: c.book_id == b.id and c.main,
        where: b.series_id == ^series_id and is_nil(b.deleted_at),
        select: %{
          id: b.id,
          issue_number: b.issue_number,
          volume: b.volume,
          title: b.title,
          year: b.year,
          page_count: b.page_count,
          blurhash: c.blurhash
        }
      )
      |> Repo.all()
      |> sort_reading_order()

    idx = Enum.find_index(siblings, &(&1.id == id))

    prev = idx && idx > 0 && Enum.at(siblings, idx - 1)
    next = idx && Enum.at(siblings, idx + 1)

    {with_series(prev, book), with_series(next, book)}
  end

  # Siblings share the book's series; carrying it gives their links the full slug.
  defp with_series(sibling, %{series: %Series{} = series}) when is_map(sibling),
    do: Map.put(sibling, :series, series)

  defp with_series(sibling, _book), do: sibling || nil

  @doc "How many of `books` carry each volume, as `%{volume => count}`."
  def volume_counts(books), do: Enum.frequencies_by(books, & &1.volume)

  @doc "`volume_counts/1` for a book's series; empty for standalone books."
  def series_volume_counts(_access, %{series_id: nil}), do: %{}

  def series_volume_counts(access, %{series_id: series_id}) do
    from(b in Access.books(access),
      where: b.series_id == ^series_id and is_nil(b.deleted_at),
      group_by: b.volume,
      select: {b.volume, count(b.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Sorts one series' books into reading order: by volume when the books span
  more than one, then issue number, then title. Missing numbers sort last, so
  volume-only trades order by volume and a stray untagged issue doesn't jump
  behind its single-volume siblings.
  """
  def sort_reading_order(books) do
    multi_volume? = books |> Enum.map(& &1.volume) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> length() > 1

    Enum.sort_by(books, fn b ->
      vol = {is_nil(b.volume), b.volume || 0}
      issue = {is_nil(b.issue_number), if(b.issue_number, do: Decimal.to_float(b.issue_number), else: 0.0)}
      if multi_volume?, do: {vol, issue, b.title || ""}, else: {issue, vol, b.title || ""}
    end)
  end

  def list_series(library_id, opts \\ []) do
    sort = Keyword.get(opts, :sort, "title_asc")
    limit = Keyword.get(opts, :limit)
    offset = Keyword.get(opts, :offset, 0)
    access = access!(opts)

    query =
      from s in Access.series(access),
        left_join: b in ^Access.books(access),
        on: b.series_id == s.id and is_nil(b.deleted_at),
        where: s.library_id == ^library_id and is_nil(s.deleted_at),
        group_by: s.id,
        select: %{s | issue_count: count(b.id)},
        offset: ^offset

    query = if limit, do: limit(query, ^limit), else: query

    query =
      case sort do
        "title_desc" -> order_by(query, [s], desc: s.name)
        "year_asc" -> order_by(query, [s], asc_nulls_last: s.start_year, asc: s.name)
        "year_desc" -> order_by(query, [s], desc_nulls_last: s.start_year, asc: s.name)
        "added_asc" -> order_by(query, [s], asc: s.inserted_at)
        "added_desc" -> order_by(query, [s], desc: s.inserted_at)
        _ -> order_by(query, [s], asc: s.name)
      end

    Repo.all(query) |> Repo.preload(:publishers) |> attach_series_blurhashes(access)
  end

  def get_series!(id), do: Repo.get!(Series, id)

  def get_series(id), do: Repo.get(Series, id)

  @doc "Series by id, raising `Ecto.NoResultsError` unless `access` can see it."
  def get_series!(access, id), do: Repo.get!(Access.series(access), id)

  def get_series_with_books(access, id) do
    books_query =
      from(b in Access.books(access),
        where: is_nil(b.deleted_at),
        order_by: [asc: b.issue_number]
      )

    get_series!(access, id) |> Repo.preload([:publishers, books: {books_query, [:cover]}])
  end

  @doc """
  Saves reading progress; `{:error, :not_found}` unless `access` can see the book.

  `page` is the page index (EPUB: location). Options:

    * `:progression` - how far through the book, 0..1; worked out from `page`
      and the book's page count when not given
    * `:locator` - where exactly, see `Stashix.Library.ReadingProgress`
    * `:at` - when the reader got there (`NaiveDateTime`, UTC); now when
      not given, and never later than now
  """
  def update_progress(access, user_id, book_id, page, opts \\ []) do
    case Repo.one(from(b in Access.books(access), where: b.id == ^book_id, select: b.page_count)) do
      nil -> {:error, :not_found}
      count -> put_progress(user_id, book_id, page, count, opts)
    end
  end

  defp put_progress(user_id, book_id, page, count, opts) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)
    now = if opts[:at], do: Enum.min([opts[:at] |> NaiveDateTime.truncate(:second), now], NaiveDateTime), else: now
    progression = clamp_progression(opts[:progression]) || ReadingProgress.progression(page, count)
    locator = opts[:locator] && Map.put(opts[:locator], "progression", progression)

    Repo.insert(
      %ReadingProgress{
        user_id: user_id,
        book_id: book_id,
        current_page: page,
        progression: progression,
        locator: locator,
        updated_at: now
      },
      on_conflict: [set: [current_page: page, progression: progression, locator: locator, updated_at: now]],
      conflict_target: [:user_id, :book_id]
    )
  end

  defp clamp_progression(p) when is_number(p), do: p |> max(0.0) |> min(1.0) |> Kernel.*(1.0)
  defp clamp_progression(_), do: nil

  @doc """
  Marks the books of `items` (`{:book | :series, id}`, see `picked_books/2`)
  read or unread for the user: read puts them on their last page, unread back
  at the start. Returns the ids of the books changed.
  """
  def set_read(access, user_id, items, read?) do
    books = picked_books(access, items)
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    books
    |> Enum.map(fn b ->
      %{
        id: Ecto.UUID.generate(),
        user_id: user_id,
        book_id: b.id,
        current_page: if(read?, do: max(b.page_count - 1, 0), else: 0),
        progression: if(read?, do: 1.0, else: 0.0),
        locator: nil,
        updated_at: now
      }
    end)
    |> Enum.chunk_every(1000)
    |> Enum.each(
      &Repo.insert_all(ReadingProgress, &1,
        on_conflict: {:replace, [:current_page, :progression, :locator, :updated_at]},
        conflict_target: [:user_id, :book_id]
      )
    )

    Enum.map(books, & &1.id)
  end

  @doc """
  The visible books of picked items, each `{:book, id}` or `{:series, id}`:
  in the order picked, a series as its books in reading order, each book once.
  """
  def picked_books(access, items) do
    book_ids = for {:book, id} <- items, do: id
    series_ids = for {:series, id} <- items, do: id

    books =
      from(b in Access.books(access),
        where: is_nil(b.deleted_at) and (b.id in ^book_ids or b.series_id in ^series_ids)
      )
      |> Repo.all()

    by_id = Map.new(books, &{&1.id, &1})
    by_series = Enum.group_by(books, & &1.series_id)

    items
    |> Enum.flat_map(fn
      {:book, id} -> List.wrap(by_id[id])
      {:series, id} -> sort_reading_order(by_series[id] || [])
    end)
    |> Enum.uniq_by(& &1.id)
  end

  @doc """
  The files to download `books` as, in their order: per book its best format
  (`Stashix.Media.Formats.reading_rank/1`), or every file in `formats` when
  given; only books in libraries the viewer may download from.
  `[{book, book_file}]`.
  """
  def download_files(access, books, formats \\ nil) do
    files_query = from(f in BookFile, where: is_nil(f.deleted_at))

    books
    |> Enum.filter(&Access.can_download?(access, &1.library_id))
    |> Repo.preload(files: files_query)
    |> Enum.flat_map(fn book ->
      files = Enum.sort_by(book.files, &Stashix.Media.Formats.reading_rank(&1.format))

      picked =
        case formats do
          nil -> Enum.take(files, 1)
          formats -> Enum.filter(files, &(&1.format in formats))
        end

      Enum.map(picked, &{book, &1})
    end)
  end

  def get_progress(user_id, book_id) do
    Repo.get_by(ReadingProgress, user_id: user_id, book_id: book_id)
  end

  def progress_map(_user_id, []), do: %{}

  @doc "Share read (0..1) of each started book in `book_ids`, by id."
  def progress_map(user_id, book_ids) do
    from(rp in ReadingProgress,
      where: rp.user_id == ^user_id and rp.book_id in ^book_ids and rp.progression > 0.0,
      select: {rp.book_id, rp.progression}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "The page each started book in `book_ids` is open at, by id."
  def current_pages(_user_id, []), do: %{}

  def current_pages(user_id, book_ids) do
    from(rp in ReadingProgress,
      where: rp.user_id == ^user_id and rp.book_id in ^book_ids and rp.progression > 0.0,
      select: {rp.book_id, rp.current_page}
    )
    |> Repo.all()
    |> Map.new()
  end

  def in_progress_books(access, user_id, limit \\ 20) do
    results =
      from(rp in ReadingProgress,
        where: rp.user_id == ^user_id and rp.progression > 0.0 and rp.progression < 1.0,
        join: b in ^Access.books(access),
        on: b.id == rp.book_id and is_nil(b.deleted_at),
        order_by: [desc: rp.updated_at],
        limit: ^limit,
        select: {b, rp}
      )
      |> Repo.all()

    books = Enum.map(results, fn {book, _} -> book end)

    series_query =
      from s in Series,
        left_join: b in ^Access.books(access),
        on: b.series_id == s.id and is_nil(b.deleted_at),
        group_by: s.id,
        select: %{s | issue_count: count(b.id)}

    loaded_map =
      Repo.preload(books, [:cover, [series: series_query]]) |> Map.new(&{&1.id, &1})

    Enum.map(results, fn {book, rp} ->
      %{book: loaded_map[book.id], current_page: rp.current_page, progression: rp.progression}
    end)
  end

  def next_issue_books(access, user_id, limit \\ 20) do
    completed_by_series =
      from(rp in ReadingProgress,
        where: rp.user_id == ^user_id and rp.progression >= 1.0,
        join: b in ^Access.books(access),
        on: b.id == rp.book_id and is_nil(b.deleted_at) and not is_nil(b.series_id),
        group_by: b.series_id,
        order_by: [desc: max(rp.updated_at)],
        select: {b.series_id, max(b.issue_number)},
        limit: ^limit
      )
      |> Repo.all()

    valid = Enum.reject(completed_by_series, fn {_, issue} -> is_nil(issue) end)

    if valid == [] do
      []
    else
      series_ids = Enum.map(valid, &elem(&1, 0))
      max_issues = Map.new(valid)

      from(b in Access.books(access),
        where: b.series_id in ^series_ids and is_nil(b.deleted_at),
        left_join: rp in ReadingProgress,
        on: rp.book_id == b.id and rp.user_id == ^user_id,
        where: is_nil(rp.id) or rp.progression == 0.0,
        order_by: [asc: b.series_id, asc_nulls_last: b.issue_number],
        preload: [:cover, :series]
      )
      |> Repo.all()
      |> Enum.filter(fn b ->
        max = Map.get(max_issues, b.series_id)
        not is_nil(max) and not is_nil(b.issue_number) and b.issue_number > max
      end)
      |> Enum.uniq_by(& &1.series_id)
      |> Enum.take(limit)
    end
  end

  @doc """
  Books matching a text search, best first; an identifier (`isbn:…`, a bare
  ISBN, `goodreads:…`, see `identifier_query/1`) matches that id instead.
  Backs the API and OPDS searches.
  """
  def search_books(query_string, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)

    base =
      from(b in Access.books(access!(opts)),
        as: :book,
        where: is_nil(b.deleted_at),
        preload: [:cover, :series],
        limit: ^limit,
        offset: ^offset
      )

    case {identifier_query(query_string), custom_query(query_string)} do
      {{source, value}, _} ->
        base |> filter_book_identifier(source, value) |> order_by([b], asc: b.title)

      {nil, {label, value}} ->
        base |> filter_book_custom(label, value) |> order_by([b], asc: b.title)

      {nil, nil} ->
        from(b in base,
          where: text_match(b, query_string),
          order_by: [desc: text_rank(b, query_string)]
        )
    end
    |> Repo.all()
  end

  def search_all(query_string, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)
    access = access!(opts)

    issues =
      from(b in Access.books(access),
        where: text_match(b, query_string) and is_nil(b.deleted_at) and b.type == "issue",
        order_by: [desc: text_rank(b, query_string)],
        preload: [:cover, :series],
        limit: ^limit
      )
      |> Repo.all()

    books =
      from(b in Access.books(access),
        where: text_match(b, query_string) and is_nil(b.deleted_at) and b.type == "standalone",
        order_by: [desc: text_rank(b, query_string)],
        preload: [:cover, :series],
        limit: ^limit
      )
      |> Repo.all()

    pattern = "%#{String.replace(query_string, "%", "\\%")}%"

    series =
      from(s in Access.series(access),
        left_join: b in ^Access.books(access),
        on: b.series_id == s.id and is_nil(b.deleted_at),
        where: ilike(s.name, ^pattern) and is_nil(s.deleted_at),
        group_by: s.id,
        order_by: [asc: s.name],
        select: %{s | issue_count: count(b.id)},
        limit: ^limit
      )
      |> Repo.all()
      |> attach_series_blurhashes(access)

    %{series: series, issues: issues, books: books}
  end

  # ---------------------------------------------------------------------------
  # Filtered search (search page)
  #
  # `filters` is a map with any of:
  #   :q            - free text (full-text on books, ilike on series names)
  #   :types        - list of book types ("issue", "standalone")
  #   :year_from    - integer, inclusive
  #   :year_to      - integer, inclusive
  #   :age_ratings  - list of age rating atoms
  #   :library_id   - library UUID
  #   :publisher_id - canonical publisher UUID (aliases are included)
  #   :genre / :tag / :character / :team / :location - lists of names; a book
  #                   must have all of them
  #   :formats      - list of file format atoms; a book needs a file in any of them
  #   :read_status  - "unread" | "in_progress" | "read" (requires :user_id)
  #   :user_id      - current user, for read status
  #   :sort         - "relevance" | "title_asc" | "title_desc" | "year_asc" |
  #                   "year_desc" | "added_desc" | "added_asc"
  # ---------------------------------------------------------------------------

  def search_filtered_books(filters, opts \\ []) do
    limit = Keyword.get(opts, :limit, 48)
    offset = Keyword.get(opts, :offset, 0)
    base = filtered_books_query(filters, access!(opts))

    total = Repo.aggregate(base, :count, :id)

    books =
      base
      |> sort_filtered_books(filters)
      |> limit(^limit)
      |> offset(^offset)
      |> preload([:cover, :series])
      |> Repo.all()

    {books, total}
  end

  def search_filtered_series(filters, opts \\ []) do
    limit = Keyword.get(opts, :limit, 48)
    offset = Keyword.get(opts, :offset, 0)
    access = access!(opts)
    base = filtered_series_query(filters, access)

    total = Repo.aggregate(base, :count, :id)

    series =
      from([series: s] in base,
        left_join: b in ^Access.books(access),
        on: b.series_id == s.id and is_nil(b.deleted_at),
        group_by: s.id,
        select: %{s | issue_count: count(b.id)},
        limit: ^limit,
        offset: ^offset
      )
      |> sort_filtered_series(filters)
      |> Repo.all()
      |> attach_series_blurhashes(access)

    {series, total}
  end

  @doc "Count of `search_filtered_books/2` matches, without loading them."
  def count_filtered_books(filters, opts \\ []) do
    filters |> filtered_books_query(access!(opts)) |> Repo.aggregate(:count, :id)
  end

  @doc "Count of `search_filtered_series/2` matches, without loading them."
  def count_filtered_series(filters, opts \\ []) do
    filters |> filtered_series_query(access!(opts)) |> Repo.aggregate(:count, :id)
  end

  @doc """
  `[{year, book_count}]` for every release year that has books, ascending.
  Year is the book's year, falling back to its cover date.
  """
  def book_year_counts(access) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at),
      where: not is_nil(fragment("COALESCE(?, EXTRACT(YEAR FROM ?)::int)", b.year, b.cover_date)),
      group_by: fragment("1"),
      order_by: fragment("1"),
      select: {fragment("COALESCE(?, EXTRACT(YEAR FROM ?)::int)", b.year, b.cover_date), count(b.id)}
    )
    |> Repo.all()
  end

  @doc "File formats of the (non-deleted) books in `access`, in schema order."
  def book_formats_present(access) do
    present =
      from(bf in BookFile,
        join: b in ^Access.books(access),
        on: b.id == bf.book_id and is_nil(b.deleted_at),
        where: is_nil(bf.deleted_at),
        distinct: true,
        select: bf.format
      )
      |> Repo.all()

    Enum.filter(Ecto.Enum.values(BookFile, :format), &(&1 in present))
  end

  @doc """
  Creators whose name contains `term`, prefix matches first, then by how many
  (non-deleted) books credit them. Returns `[%{id, name, credits}]`.

  Options: `:limit` (default 8), `:exclude` (creator ids to leave out).
  """
  def search_creators(term, opts \\ []) do
    term = String.trim(term)
    limit = Keyword.get(opts, :limit, 8)
    exclude = Keyword.get(opts, :exclude, [])
    access = access!(opts)

    if term == "" do
      []
    else
      from(cr in Stashix.Library.Creator,
        join: c in assoc(cr, :credits),
        join: b in ^Access.books(access),
        on: b.id == c.book_id and is_nil(b.deleted_at),
        where: ilike(cr.name, ^like_pattern(term)) and cr.id not in ^exclude,
        group_by: cr.id,
        order_by: [
          desc: fragment("? ILIKE ?", cr.name, ^(like_escape(term) <> "%")),
          desc: count(b.id, :distinct),
          asc: cr.name
        ],
        limit: ^limit,
        select: %{id: cr.id, name: cr.name, credits: count(b.id, :distinct)}
      )
      |> Repo.all()
    end
  end

  @doc "Creators for `ids`, in the order given (unknown ids are dropped)."
  def get_creators([]), do: []

  def get_creators(ids) do
    by_id =
      from(cr in Stashix.Library.Creator, where: cr.id in ^ids)
      |> Repo.all()
      |> Map.new(&{&1.id, &1})

    ids |> Enum.map(&by_id[&1]) |> Enum.reject(&is_nil/1)
  end

  def get_creator!(id), do: Repo.get!(Stashix.Library.Creator, id)

  @doc """
  What a creator worked on among the books `access` can see, split by role
  heading (`Stashix.Metadata.Roles`).

  Returns `%{books: n, first_year: y, last_year: y, groups: %{heading => works},
  book_groups: %{heading => books}}`.

  Each work is one series (or one book outside a series):
  `%{series_id, book_id, name, count, first_year, last_year, roles}`. `count`
  is the number of distinct books, `roles` the detailed roles held there.

  Each book is one credited book: `%{id, type, title, series_name,
  issue_number, year, roles}`.
  """
  def creator_works(access, creator_id) do
    rows =
      from(c in Stashix.Library.BookCredit,
        join: b in ^Access.books(access),
        on: b.id == c.book_id and is_nil(b.deleted_at),
        left_join: s in Series,
        on: s.id == b.series_id,
        where: c.creator_id == ^creator_id,
        select: %{
          role: c.role,
          book_id: b.id,
          series_id: b.series_id,
          name: coalesce(s.name, b.title),
          series_name: s.name,
          title: b.title,
          sort_title: b.sort_title,
          type: b.type,
          issue_number: b.issue_number,
          year: b.year
        }
      )
      |> Repo.all()

    years = rows |> Enum.map(& &1.year) |> Enum.reject(&is_nil/1)

    by_heading = Enum.group_by(rows, &Stashix.Metadata.Roles.group_of(&1.role))

    %{
      books: rows |> Enum.uniq_by(& &1.book_id) |> length(),
      first_year: Enum.min(years, fn -> nil end),
      last_year: Enum.max(years, fn -> nil end),
      groups: Map.new(by_heading, fn {heading, rows} -> {heading, works_from_credit_rows(rows)} end),
      book_groups: Map.new(by_heading, fn {heading, rows} -> {heading, books_from_credit_rows(rows)} end)
    }
  end

  defp books_from_credit_rows(rows) do
    rows
    |> Enum.group_by(& &1.book_id)
    |> Enum.map(fn {id, [first | _] = rows} ->
      first
      |> Map.take([:type, :title, :sort_title, :series_name, :issue_number, :year])
      |> Map.merge(%{id: id, roles: rows |> Enum.map(& &1.role) |> Enum.uniq()})
    end)
  end

  defp works_from_credit_rows(rows) do
    rows
    |> Enum.group_by(&(&1.series_id || {:book, &1.book_id}))
    |> Enum.map(fn {_key, [first | _] = rows} ->
      years = rows |> Enum.map(& &1.year) |> Enum.reject(&is_nil/1)

      %{
        series_id: first.series_id,
        book_id: if(is_nil(first.series_id), do: first.book_id),
        name: first.name,
        count: rows |> Enum.uniq_by(& &1.book_id) |> length(),
        first_year: Enum.min(years, fn -> nil end),
        last_year: Enum.max(years, fn -> nil end),
        roles: rows |> Enum.map(& &1.role) |> Enum.uniq()
      }
    end)
  end

  @doc "Series by id that `access` can see, with cover blurhashes and stacks attached; order is not kept."
  def list_series_by_ids(_access, []), do: []

  def list_series_by_ids(access, ids) do
    from(s in Access.series(access), where: s.id in ^ids and is_nil(s.deleted_at))
    |> Repo.all()
    |> attach_series_blurhashes(access)
  end

  @doc "Books by id that `access` can see, with cover and series preloaded; order is not kept."
  def list_books_by_ids(_access, []), do: []

  def list_books_by_ids(access, ids) do
    from(b in Access.books(access), where: b.id in ^ids and is_nil(b.deleted_at), preload: [:cover, :series])
    |> Repo.all()
  end

  @book_facets %{
    genre: Stashix.Library.BookGenre,
    tag: Stashix.Library.BookTag,
    character: Stashix.Library.BookCharacter,
    team: Stashix.Library.BookTeam,
    location: Stashix.Library.BookLocation
  }

  @doc "Book facets that can be filtered by name in search."
  def book_facets, do: Map.keys(@book_facets)

  @doc "Whether any book has an entry for the facet at all."
  def facet_any?(facet), do: Repo.exists?(Map.fetch!(@book_facets, facet))

  @doc """
  Names in a book facet (`:genre`, `:tag`, `:character`, `:team`, `:location`) containing
  `term`, prefix matches first, then by how many (non-deleted) books use them.
  Returns `[%{name, books}]`.

  Options: `:limit` (default 8), `:exclude` (names to leave out).
  """
  def search_facet_names(facet, term, opts \\ []) do
    term = String.trim(term)
    limit = Keyword.get(opts, :limit, 8)
    exclude = Keyword.get(opts, :exclude, [])
    access = access!(opts)

    if term == "" do
      []
    else
      from(f in Map.fetch!(@book_facets, facet),
        join: b in ^Access.books(access),
        on: b.id == f.book_id and is_nil(b.deleted_at),
        where: ilike(f.name, ^like_pattern(term)) and f.name not in ^exclude,
        group_by: f.name,
        order_by: [
          desc: fragment("? ILIKE ?", f.name, ^(like_escape(term) <> "%")),
          desc: count(b.id, :distinct),
          asc: f.name
        ],
        limit: ^limit,
        select: %{name: f.name, books: count(b.id, :distinct)}
      )
      |> Repo.all()
    end
  end

  defp filtered_books_query(filters, access) do
    query = from(b in Access.books(access), as: :book, where: is_nil(b.deleted_at))

    query =
      case filters[:q] do
        q when is_binary(q) and q != "" ->
          case {identifier_query(q), custom_query(q)} do
            {{source, value}, _} ->
              filter_book_identifier(query, source, value)

            {nil, {label, value}} ->
              filter_book_custom(query, label, value)

            {nil, nil} ->
              pattern = like_pattern(q)

              where(
                query,
                [b],
                text_match(b, q) or exists(credit_match_query(name_pattern: pattern))
              )
          end

        _ ->
          query
      end

    query =
      case filters[:types] do
        [_ | _] = types -> where(query, [b], b.type in ^types)
        _ -> query
      end

    query
    |> filter_book_year(filters[:year_from], filters[:year_to])
    |> filter_book_attrs(filters)
    |> filter_read_status(filters[:read_status], filters[:user_id])
  end

  # Search prefixes for book identifiers, by external id source.
  @identifier_prefixes %{
    "google" => :"Google Books",
    "amazon" => :Amazon,
    "asin" => :Amazon,
    "goodreads" => :Goodreads,
    "openlibrary" => :"Open Library",
    "issn" => :ISSN,
    "doi" => :DOI,
    "metron" => :Metron,
    "comicvine" => :"Comic Vine",
    "gcd" => :"Grand Comics Database"
  }

  @doc """
  A search for one book identifier, as `{source, value}`: `isbn:…` or a bare
  ISBN-10/13 (dashes and spaces allowed) gives `{:isbn, digits}`;
  `goodreads:12067`, `google:…`, `amazon:…` and the other prefixes in
  `@identifier_prefixes` give the external id source. Anything else is nil
  (a text search).
  """
  def identifier_query(q) do
    q = String.trim(q)

    case Regex.run(~r/^([a-z]+):\s*(\S+)$/i, q) do
      [_, prefix, value] ->
        case String.downcase(prefix) do
          "isbn" -> {:isbn, isbn_digits(value)}
          prefix -> if source = @identifier_prefixes[prefix], do: {source, value}
        end

      nil ->
        digits = isbn_digits(q)

        if Regex.match?(~r/^[0-9][0-9\- ]+[0-9Xx]$/, q) and String.length(digits) in [10, 13],
          do: {:isbn, digits}
    end
  end

  @doc """
  A search in a Calibre custom column, `#label:value`, as `{label, value}`
  (label lower-case), or nil. Yes/no search true/false columns.
  """
  def custom_query(q) do
    case Regex.run(~r/^#([a-z0-9_]+):\s*(.+)$/i, String.trim(q)) do
      [_, label, value] ->
        value =
          case String.downcase(String.trim(value)) do
            yes when yes in ["yes", "true", "y"] -> "true"
            no when no in ["no", "false", "n"] -> "false"
            other -> other
          end

        {String.downcase(label), value}

      nil ->
        nil
    end
  end

  # Matches anywhere in the value's text (a list's or series' JSON included),
  # ignoring case.
  defp filter_book_custom(query, label, value) do
    where(
      query,
      [book: b],
      ilike(fragment("(?->?->>'value')", b.calibre_fields, ^label), ^like_pattern(value))
    )
  end

  defp isbn_digits(value), do: value |> String.upcase() |> String.replace(~r/[^0-9X]/, "")

  defp filter_book_identifier(query, :isbn, digits) do
    where(query, [book: b], fragment("regexp_replace(upper(coalesce(?, '')), '[^0-9X]', '', 'g') = ?", b.isbn, ^digits))
  end

  defp filter_book_identifier(query, source, value) do
    value = String.downcase(value)

    where(
      query,
      [book: b],
      exists(
        from(e in Stashix.Library.BookExternalId,
          where:
            e.book_id == parent_as(:book).id and e.source == ^source and fragment("lower(?)", e.source_id) == ^value,
          select: 1
        )
      )
    )
  end

  # Credits on the parent book (bound as :book), narrowed by any of
  # :name_pattern (ilike on creator name), :creator_id and :role.
  defp credit_match_query(opts) do
    query =
      from(c in Stashix.Library.BookCredit,
        join: cr in assoc(c, :creator),
        where: c.book_id == parent_as(:book).id,
        select: 1
      )

    query =
      if pattern = opts[:name_pattern],
        do: where(query, [_c, cr], ilike(cr.name, ^pattern)),
        else: query

    query =
      if creator_id = opts[:creator_id],
        do: where(query, [c], c.creator_id == ^creator_id),
        else: query

    query =
      case opts[:creator_ids] do
        [_ | _] = ids -> where(query, [c], c.creator_id in ^ids)
        _ -> query
      end

    if role = opts[:role], do: where(query, [c], c.role == ^role), else: query
  end

  defp like_pattern(term), do: "%#{like_escape(term)}%"

  # "sea worth" -> "sea:* & worth:*". Only letters and digits survive, so
  # to_tsquery never sees its operators.
  defp prefix_tsquery(q) do
    ~r/[\p{L}\p{N}]+/u
    |> Regex.scan(q)
    |> Enum.map_join(" & ", fn [word] -> word <> ":*" end)
  end

  defp like_escape(term), do: String.replace(term, ~r/[\\%_]/, "\\\\\\0")

  # "all": every creator is credited on the book (each in `role`, if given).
  # "any": at least one of them is.
  defp filter_book_creators(query, [], _match, nil), do: query

  defp filter_book_creators(query, [], _match, role),
    do: where(query, exists(credit_match_query(role: role)))

  defp filter_book_creators(query, ids, "any", role),
    do: where(query, exists(credit_match_query(creator_ids: ids, role: role)))

  defp filter_book_creators(query, ids, _all, role) do
    Enum.reduce(ids, query, fn id, q ->
      where(q, exists(credit_match_query(creator_id: id, role: role)))
    end)
  end

  # Shared by books and series-with-matching-books: age rating, library,
  # publisher, genre/tag/character/team/location, creator/role, file format. Expects the book binding to be named :book.
  defp filter_book_attrs(query, filters) do
    query = filter_book_creators(query, filters[:creator_ids] || [], filters[:creator_match], filters[:role])

    query =
      case filters[:age_ratings] do
        [_ | _] = ratings -> where(query, [book: b], b.age_rating in ^ratings)
        _ -> query
      end

    query =
      if filters[:library_id],
        do: where(query, [book: b], b.library_id == ^filters[:library_id]),
        else: query

    query =
      if filters[:publisher_id] do
        bins = publisher_id_bins(filters[:publisher_id])

        where(
          query,
          [book: b],
          exists(
            from(bp in "book_publishers",
              where: bp.book_id == parent_as(:book).id and bp.publisher_id in ^bins,
              select: 1
            )
          )
        )
      else
        query
      end

    query =
      case filters[:formats] do
        [_ | _] = formats ->
          where(
            query,
            [book: b],
            exists(
              from(bf in BookFile,
                where: bf.book_id == parent_as(:book).id and is_nil(bf.deleted_at) and bf.format in ^formats,
                select: 1
              )
            )
          )

        _ ->
          query
      end

    Enum.reduce(@book_facets, query, fn {key, schema}, query ->
      filter_book_named(query, schema, filters[key])
    end)
  end

  # Keep books that have a row in `schema` (genres, tags, …) for every given name.
  defp filter_book_named(query, schema, names) do
    names
    |> List.wrap()
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.reduce(query, fn name, query ->
      where(
        query,
        [book: b],
        exists(from(r in schema, where: r.book_id == parent_as(:book).id and r.name == ^name, select: 1))
      )
    end)
  end

  defp filter_book_year(query, nil, nil), do: query

  defp filter_book_year(query, from_year, to_year) do
    year = dynamic([book: b], fragment("COALESCE(?, EXTRACT(YEAR FROM ?)::int)", b.year, b.cover_date))
    query = if from_year, do: where(query, ^dynamic(^year >= ^from_year)), else: query
    if to_year, do: where(query, ^dynamic(^year <= ^to_year)), else: query
  end

  defp filter_read_status(query, status, user_id)
       when status in ["unread", "in_progress", "read"] and not is_nil(user_id) do
    query =
      join(query, :left, [book: b], rp in ReadingProgress,
        as: :progress,
        on: rp.book_id == b.id and rp.user_id == ^user_id
      )

    case status do
      "unread" ->
        where(query, [progress: rp], is_nil(rp.id) or rp.progression == 0.0)

      "in_progress" ->
        where(query, [progress: rp], rp.progression > 0.0 and rp.progression < 1.0)

      "read" ->
        where(query, [progress: rp], rp.progression >= 1.0)
    end
  end

  defp filter_read_status(query, _status, _user_id), do: query

  defp sort_filtered_books(query, filters) do
    case {filters[:sort], filters[:q]} do
      {"relevance", q} when is_binary(q) and q != "" ->
        order_by(query, [b],
          desc: text_rank(b, q),
          asc: b.title
        )

      {"title_desc", _} ->
        order_by(query, [b], desc: b.title)

      {"year_asc", _} ->
        order_by(query, [b], asc_nulls_last: b.year, asc: b.title)

      {"year_desc", _} ->
        order_by(query, [b], desc_nulls_last: b.year, asc: b.title)

      {"added_desc", _} ->
        order_by(query, [b], desc: b.inserted_at)

      {"added_asc", _} ->
        order_by(query, [b], asc: b.inserted_at)

      _ ->
        order_by(query, [b], asc: b.title, asc_nulls_last: b.issue_number)
    end
  end

  defp filtered_series_query(filters, access) do
    query = from(s in Access.series(access), as: :series, where: is_nil(s.deleted_at))

    query =
      case filters[:q] do
        q when is_binary(q) and q != "" ->
          pattern = like_pattern(q)

          credited_book =
            from(b in Access.books(access),
              as: :book,
              where: b.series_id == parent_as(:series).id and is_nil(b.deleted_at),
              where: exists(credit_match_query(name_pattern: pattern)),
              select: 1
            )

          where(query, [s], ilike(s.name, ^pattern) or exists(credited_book))

        _ ->
          query
      end

    query =
      if filters[:library_id],
        do: where(query, [s], s.library_id == ^filters[:library_id]),
        else: query

    query =
      if filters[:year_from],
        do: where(query, [s], s.start_year >= ^filters[:year_from]),
        else: query

    query =
      if filters[:year_to],
        do: where(query, [s], s.start_year <= ^filters[:year_to]),
        else: query

    query =
      case filters[:series_status] do
        "ongoing" -> where(query, [s], s.ongoing == true)
        "completed" -> where(query, [s], s.ongoing == false)
        _ -> query
      end

    # Book-level filters: keep series that contain at least one matching book.
    book_filters =
      Map.take(filters, [:age_ratings, :publisher_id, :creator_ids, :creator_match, :role, :formats | book_facets()])

    if Enum.any?(book_filters, fn {k, v} -> k != :creator_match and v not in [nil, []] end) do
      book_query =
        from(b in Access.books(access),
          as: :book,
          where: b.series_id == parent_as(:series).id and is_nil(b.deleted_at),
          select: 1
        )
        |> filter_book_attrs(book_filters)

      where(query, [s], exists(book_query))
    else
      query
    end
  end

  defp sort_filtered_series(query, filters) do
    case filters[:sort] do
      "title_desc" -> order_by(query, [s], desc: s.name)
      "year_asc" -> order_by(query, [s], asc_nulls_last: s.start_year, asc: s.name)
      "year_desc" -> order_by(query, [s], desc_nulls_last: s.start_year, asc: s.name)
      "added_desc" -> order_by(query, [s], desc: s.inserted_at)
      "added_asc" -> order_by(query, [s], asc: s.inserted_at)
      _ -> order_by(query, [s], asc: s.name)
    end
  end

  def get_series_cover(access, series_id) do
    series = get_series!(access, series_id)

    case series_folder_cover(access, series) do
      %SeriesCover{path: path} -> path
      nil -> first_issue_cover_path(access, series_id)
    end
  end

  defp first_issue_cover_path(access, series_id) do
    from(bc in BookCover,
      join: b in ^Access.books(access),
      on: b.id == bc.book_id,
      where: bc.main and b.series_id == ^series_id and is_nil(b.deleted_at),
      order_by: [asc_nulls_last: b.issue_number, asc: b.inserted_at],
      limit: 1,
      select: bc.path
    )
    |> Repo.one()
  end

  @doc """
  The main folder cover of the series (`%SeriesCover{}`, from the scan), or
  nil. The folder cover is unrated, so it is only returned to users who can
  see every book of the series; others fall back to the cover of a book they
  can see.
  """
  def series_folder_cover(access, series) do
    cover = Repo.one(from c in SeriesCover, where: c.series_id == ^series.id and c.main)
    if cover && sees_whole_series?(access, series.id), do: cover
  end

  defp sees_whole_series?(access, series_id), do: series_with_hidden_books(access, [series_id]) == []

  @doc "Every cover of a book the user may see, main first (see `Stashix.Covers.in_order/1`)."
  def list_book_covers(access, book_id) do
    book = get_book!(access, book_id)
    Repo.all(from c in BookCover, where: c.book_id == ^book.id) |> Stashix.Covers.in_order()
  end

  @doc "One cover of a book the user may see. Raises when either is not there."
  def get_book_cover!(access, book_id, cover_id) do
    book = get_book!(access, book_id)
    Repo.get_by!(BookCover, id: cover_id, book_id: book.id)
  end

  @doc """
  Every folder cover of a series, main first, for a user who may see every
  book in it (S8); none for anyone else.
  """
  def list_series_covers(access, series_id) do
    series = get_series!(access, series_id)

    if sees_whole_series?(access, series.id),
      do: Repo.all(from c in SeriesCover, where: c.series_id == ^series.id) |> Stashix.Covers.in_order(),
      else: []
  end

  @doc "One folder cover of a series, under the same rule as `list_series_covers/2`. Raises otherwise."
  def get_series_folder_cover!(access, series_id, cover_id) do
    series = get_series!(access, series_id)
    cover = Repo.get_by!(SeriesCover, id: cover_id, series_id: series.id)
    if sees_whole_series?(access, series.id), do: cover, else: raise(Ecto.NoResultsError, queryable: SeriesCover)
  end

  def update_series_counts(library_id) do
    {:ok, uuid_bin} = Ecto.UUID.dump(library_id)

    Repo.query!(
      """
      UPDATE series
      SET issue_count = (
        SELECT COUNT(*) FROM books
        WHERE books.series_id = series.id AND books.deleted_at IS NULL
      )
      WHERE series.library_id = $1
      """,
      [uuid_bin]
    )
  end

  def load_series_cache(library_id) do
    from(s in Series,
      where: s.library_id == ^library_id and is_nil(s.deleted_at),
      select: {s.path, s}
    )
    |> Repo.all()
    |> Map.new()
  end

  def load_hash_series_map(library_id, hashes) do
    from(bf in BookFile,
      join: b in Book,
      on: b.id == bf.book_id,
      join: s in Series,
      on: s.id == b.series_id,
      where: b.library_id == ^library_id and bf.file_hash in ^hashes and is_nil(bf.deleted_at),
      select: {bf.file_hash, s}
    )
    |> Repo.all()
    |> Map.new()
  end

  def find_series_by_book_hashes(library_id, hashes) do
    series_id =
      from(bf in BookFile,
        join: b in Book,
        on: b.id == bf.book_id,
        where: b.library_id == ^library_id and bf.file_hash in ^hashes and is_nil(bf.deleted_at),
        group_by: b.series_id,
        order_by: [desc: count(bf.id)],
        limit: 1,
        select: b.series_id
      )
      |> Repo.one()

    case series_id do
      nil -> nil
      id -> Repo.get(Series, id)
    end
  end

  @doc """
  The library's series named `name` (any case) that no folder or Calibre
  library owns — one an OPF names — revived when it was deleted, or a new one.
  """
  def find_or_create_named_series(library_id, name) do
    existing =
      from(s in Series,
        where:
          s.library_id == ^library_id and is_nil(s.path) and is_nil(s.calibre_id) and
            fragment("lower(?)", s.name) == ^String.downcase(name),
        order_by: [asc_nulls_first: s.deleted_at],
        limit: 1
      )
      |> Repo.one()

    case existing do
      nil -> %Series{} |> Series.changeset(%{name: name, library_id: library_id}) |> Repo.insert()
      %{deleted_at: nil} = series -> {:ok, series}
      series -> series |> Series.changeset(%{deleted_at: nil}) |> Repo.update()
    end
  end

  def create_or_find_series(attrs) do
    case Repo.get_by(Series, library_id: attrs.library_id, path: attrs.path) do
      nil ->
        %Series{}
        |> Series.changeset(attrs)
        |> Repo.insert(
          on_conflict: [set: Map.to_list(Map.take(attrs, [:name, :start_year, :end_year, :ongoing]))],
          conflict_target: [:library_id, :path]
        )

      series ->
        series
        |> Series.changeset(Map.take(attrs, [:name, :start_year, :end_year, :ongoing, :path]))
        |> Repo.update()
    end
  end

  def update_series(series, attrs) do
    {publisher_ids, series_attrs} = Map.pop(attrs, "publisher_ids")

    changeset = Series.changeset(series, series_attrs)

    changeset =
      if publisher_ids do
        ids = Enum.reject(publisher_ids, &(&1 == ""))
        publishers = Repo.all(from p in Publisher, where: p.id in ^ids)
        Ecto.Changeset.put_assoc(changeset, :publishers, publishers)
      else
        changeset
      end

    Repo.update(changeset)
  end

  @doc """
  Overwrites the age rating of every non-deleted book in the series.
  With `only_unknown: true`, only books rated `:unknown` (or unset) are touched.
  Returns `{:ok, book_ids}` for the books that were updated.
  """
  def set_series_age_rating(series_id, rating, opts \\ []) when is_binary(rating) do
    case Enum.find(Ecto.Enum.values(Book, :age_rating), &(Atom.to_string(&1) == rating)) do
      nil ->
        {:error, :invalid_age_rating}

      atom ->
        now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

        query =
          from(b in Book,
            where: b.series_id == ^series_id and is_nil(b.deleted_at) and not_locked(b, "age_rating"),
            select: b.id
          )

        query =
          if opts[:only_unknown],
            do: where(query, [b], b.age_rating == :unknown or is_nil(b.age_rating)),
            else: query

        {_, ids} = Repo.update_all(query, set: [age_rating: atom, updated_at: now])

        {:ok, ids}
    end
  end

  @doc """
  Sets the language of every non-deleted issue in the series, skipping issues
  that lock it. With `only_empty: true` only issues without a language change.
  Returns `{:ok, book_ids}` for the books that were updated.
  """
  def set_series_language(series_id, language, opts \\ []) when is_binary(language) and language != "" do
    query =
      from(b in Book,
        where: b.series_id == ^series_id and is_nil(b.deleted_at) and not_locked(b, "language"),
        where: is_nil(b.language) or b.language != ^language,
        select: b.id
      )

    query = if opts[:only_empty], do: where(query, [b], is_nil(b.language) or b.language == ""), else: query
    {_, ids} = Repo.update_all(query, set: [language: language, updated_at: NaiveDateTime.utc_now(:second)])
    {:ok, ids}
  end

  @doc "Preview of `set_series_language/3`: `%{affected: [%{book, from, to}], unchanged: n}`."
  def push_language_preview(series_id, language, mode) when mode in [:replace, :fill] do
    books =
      from(b in Book,
        where: b.series_id == ^series_id and is_nil(b.deleted_at) and not_locked(b, "language"),
        order_by: [asc: b.issue_number],
        select: %{id: b.id, title: b.title, issue_number: b.issue_number, language: b.language}
      )
      |> Repo.all()

    affected =
      for book <- books,
          book.language != language,
          mode == :replace or book.language in [nil, ""],
          do: %{book: book, from: book.language, to: language}

    %{affected: affected, unchanged: length(books) - length(affected)}
  end

  @doc """
  Issues in the series whose issue number differs from the one in their file's
  name, for when a file's embedded `<Number>` is wrong (the scanner prefers it
  over the filename). Issues that lock their number are left out.
  `%{affected: [%{book, file, from, to}], unchanged: n, unparsed: n}`.
  """
  def filename_issue_numbers_preview(series_id) do
    rows =
      from(b in Book,
        join: f in BookFile,
        on: f.book_id == b.id and is_nil(f.deleted_at),
        where: b.series_id == ^series_id and is_nil(b.deleted_at) and not_locked(b, "issue_number"),
        order_by: [asc_nulls_last: b.issue_number, asc: f.path],
        select: {%{id: b.id, title: b.title, issue_number: b.issue_number}, f.path}
      )
      |> Repo.all()
      # A book with several files takes the first one's name
      |> Enum.uniq_by(fn {book, _} -> book.id end)

    parsed =
      for {book, path} <- rows do
        file = Path.basename(path)
        {book, file, Stashix.Metadata.Parser.parse_filename(Path.rootname(file))[:issue_number]}
      end

    affected =
      for {book, file, number} <- parsed,
          number != nil and not (book.issue_number && Decimal.equal?(book.issue_number, number)),
          do: %{book: book, file: file, from: book.issue_number, to: number}

    unparsed = Enum.count(parsed, fn {_, _, number} -> number == nil end)
    %{affected: affected, unparsed: unparsed, unchanged: length(parsed) - length(affected) - unparsed}
  end

  @doc """
  Sets issue numbers from `%{book_id => Decimal}` for issues in the series,
  skipping issues that lock it. Returns `{:ok, book_ids}` for the books updated.
  """
  def set_issue_numbers(series_id, numbers) when is_map(numbers) do
    now = NaiveDateTime.utc_now(:second)

    Repo.transaction(fn ->
      for {book_id, number} <- numbers,
          {1, _} <-
            [
              from(b in Book,
                where: b.id == ^book_id and b.series_id == ^series_id and is_nil(b.deleted_at),
                where: not_locked(b, "issue_number")
              )
              |> Repo.update_all(set: [issue_number: number, updated_at: now])
            ],
          do: book_id
    end)
  end

  def update_series_folder_meta(series, attrs) do
    series
    |> Series.changeset(Map.take(attrs, [:name, :path, :start_year, :end_year, :ongoing]))
    |> Repo.update()
  end

  @doc """
  Folds `source` into `target` and deletes `source`: its books, publishers, match
  reviews and the external ids and alternative names `target` lacks move over.
  `target` keeps its own metadata; `folder_meta` (path and folder-derived fields)
  is applied to it afterwards, so `target` can take over `source`'s folder.
  """
  def merge_series(%Series{id: id}, %Series{id: id}, _folder_meta), do: {:error, :same_series}

  def merge_series(%Series{} = source, %Series{} = target, folder_meta) do
    Repo.transaction(fn ->
      from(b in Book, where: b.series_id == ^source.id) |> Repo.update_all(set: [series_id: target.id])

      from(r in MatchReview, where: r.series_id == ^source.id)
      |> Repo.update_all(set: [series_id: target.id])

      taken_sources = from(e in SeriesExternalId, where: e.series_id == ^target.id, select: e.source)

      from(e in SeriesExternalId, where: e.series_id == ^source.id and e.source not in subquery(taken_sources))
      |> Repo.update_all(set: [series_id: target.id])

      taken_names = from(n in SeriesAlternativeName, where: n.series_id == ^target.id, select: n.name)

      from(n in SeriesAlternativeName, where: n.series_id == ^source.id and n.name not in subquery(taken_names))
      |> Repo.update_all(set: [series_id: target.id])

      Repo.query!(
        """
        INSERT INTO series_publishers (series_id, publisher_id)
        SELECT $1, publisher_id FROM series_publishers WHERE series_id = $2
        ON CONFLICT DO NOTHING
        """,
        [Ecto.UUID.dump!(target.id), Ecto.UUID.dump!(source.id)]
      )

      # Deleted first: the series path is unique per library, deleted rows included.
      Repo.delete!(source)

      case update_series_folder_meta(target, folder_meta) do
        {:ok, merged} -> merged
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> tap(fn _ -> SummaryCache.clear() end)
  end

  def create_book(attrs) do
    %Book{}
    |> Book.changeset(attrs)
    |> Repo.insert()
  end

  def create_book_file(attrs) do
    %BookFile{}
    |> BookFile.changeset(attrs)
    |> Repo.insert()
  end

  def update_book_file(book_file, attrs) do
    book_file
    |> BookFile.changeset(attrs)
    |> Repo.update()
  end

  def get_book_file_by_path(path) do
    Repo.get_by(BookFile, path: path)
  end

  def get_book_file_by_hash(hash) do
    from(bf in BookFile, where: bf.file_hash == ^hash and is_nil(bf.deleted_at), limit: 1)
    |> Repo.one()
  end

  def get_book_files(book_id) do
    from(bf in BookFile, where: bf.book_id == ^book_id and is_nil(bf.deleted_at))
    |> Repo.all()
  end

  def get_book_by_stem(dir, stem) do
    candidates = Enum.map(Stashix.Media.Formats.extensions(), &Path.join(dir, stem <> &1))

    from(bf in BookFile,
      join: b in Book,
      on: b.id == bf.book_id,
      where: bf.path in ^candidates and is_nil(bf.deleted_at) and is_nil(b.deleted_at),
      limit: 1,
      select: b
    )
    |> Repo.one()
  end

  # Formats the text reader can open.
  @text_formats [:pdf, :epub, :mobi, :azw3, :azw, :fb2, :fbz]

  @doc """
  Which reader opens `book_file`: `:text` or `:images`. The book's override
  wins, then the kind detected at scan. When that is unknown, the library's
  kind breaks the tie: a file the text reader can open reads as text in a
  books library, as images elsewhere.
  """
  def reader_kind(%Book{content_kind: kind}, _book_file) when kind != nil, do: kind
  def reader_kind(_book, %BookFile{content_kind: kind}) when kind != nil, do: kind

  def reader_kind(%Book{library_id: library_id}, %BookFile{format: format})
      when format in @text_formats and library_id != nil do
    if library_kind(library_id) == :books, do: :text, else: :images
  end

  def reader_kind(_book, _book_file), do: :images

  @doc "A library's kind (`:comics` or `:books`)."
  def library_kind(nil), do: :comics

  def library_kind(library_id),
    do: Repo.one(from(l in Library, where: l.id == ^library_id, select: l.kind)) || :comics

  @doc """
  A library's kind from a cache of every library's, for cards that each
  name their library. Nil when there is no such library.
  """
  def cached_library_kind(nil), do: nil

  def cached_library_kind(library_id) do
    case :persistent_term.get(__MODULE__.LibraryKinds, nil) do
      %{^library_id => kind} ->
        kind

      _missing ->
        kinds = Map.new(Repo.all(from(l in Library, select: {l.id, l.kind})))
        :persistent_term.put(__MODULE__.LibraryKinds, kinds)
        kinds[library_id]
    end
  end

  defp forget_library_kinds, do: :persistent_term.erase(__MODULE__.LibraryKinds)

  @doc """
  The file of `book` (of `format`, when given) to open in the text reader,
  or nil when it opens as pages. With several formats, the first in
  `Stashix.Media.Formats.reading_order/0` (EPUB before Kindle before PDF).
  Needs `files` preloaded.
  """
  def text_book_file(%Book{files: files} = book, format \\ nil) do
    files
    |> Enum.sort_by(&Stashix.Media.Formats.reading_rank(&1.format))
    |> Enum.find(fn file ->
      file.deleted_at == nil and file.format in @text_formats and format in [nil, file.format] and
        reader_kind(book, file) == :text
    end)
  end

  @doc """
  The file a book page starts on: of `format` when given, else the best by
  the library's kind — comics first in a comics library, the reading order
  (`Stashix.Media.Formats.reading_order/0`, EPUB first) in a books library.
  """
  def get_preferred_book_file(book, format \\ nil) do
    files =
      case book.files do
        %Ecto.Association.NotLoaded{} ->
          from(bf in BookFile,
            where: bf.book_id == ^book.id and is_nil(bf.deleted_at),
            order_by: [asc: bf.format]
          )
          |> Repo.all()

        files ->
          files
      end

    if format do
      fmt = if is_atom(format), do: format, else: String.to_existing_atom(to_string(format))
      Enum.find(files, &(&1.format == fmt)) || List.first(files)
    else
      format_priority =
        if book.library_id && library_kind(book.library_id) == :books,
          do: Stashix.Media.Formats.reading_order(),
          else: [:cbz, :cbr, :cb7, :epub, :azw3, :mobi, :azw, :fb2, :fbz, :pdf]

      Enum.min_by(
        files,
        &Enum.find_index(format_priority, fn f -> f == &1.format end),
        fn -> nil end
      )
    end
  end

  def get_publisher!(id), do: Repo.get!(Publisher, id)
  def get_publisher(id), do: Repo.get(Publisher, id)

  def get_publisher_with_aliases!(access, id) do
    Repo.get!(visible_publishers(access), id) |> Repo.preload([:aliases, :canonical])
  end

  # Publishers credited on a book or series `access` can see, plus the
  # canonical publishers of those (so a master shows when only an alias is used).
  defp visible_publishers(%Access{all?: true}), do: from(p in Publisher)

  defp visible_publishers(access) do
    book_pubs =
      from(bp in "book_publishers",
        join: b in ^Access.books(access),
        on: b.id == bp.book_id and is_nil(b.deleted_at),
        select: type(bp.publisher_id, :binary_id)
      )

    series_pubs =
      from(sp in "series_publishers",
        join: s in subquery(Access.series(access)),
        on: s.id == sp.series_id and is_nil(s.deleted_at),
        select: type(sp.publisher_id, :binary_id)
      )

    used = union(book_pubs, ^series_pubs)

    masters =
      from(p in Publisher,
        where: p.id in subquery(used) and not is_nil(p.canonical_publisher_id),
        select: p.canonical_publisher_id
      )

    from(p in Publisher, where: p.id in subquery(used) or p.id in subquery(masters))
  end

  def set_publisher_alias(alias_id, master_id) when alias_id == master_id,
    do: {:error, :same_publisher}

  def set_publisher_alias(alias_id, master_id) do
    Repo.get!(Publisher, alias_id)
    |> Publisher.changeset(%{canonical_publisher_id: master_id})
    |> Repo.update()
  end

  def remove_publisher_alias(publisher_id) do
    Repo.get!(Publisher, publisher_id)
    |> Publisher.changeset(%{canonical_publisher_id: nil})
    |> Repo.update()
  end

  defp publisher_id_bins(publisher_id) do
    alias_bins =
      from(p in Publisher,
        where: p.canonical_publisher_id == ^publisher_id,
        select: p.id
      )
      |> Repo.all()
      |> Enum.map(&Ecto.UUID.dump!/1)

    [Ecto.UUID.dump!(publisher_id) | alias_bins]
  end

  def list_publisher_series(publisher_id, opts \\ []) do
    sort = Keyword.get(opts, :sort, "title_asc")
    limit = Keyword.get(opts, :limit, 48)
    offset = Keyword.get(opts, :offset, 0)
    access = access!(opts)
    pub_bins = publisher_id_bins(publisher_id)

    query =
      from s in Access.series(access),
        join: sp in "series_publishers",
        on: sp.series_id == s.id,
        where: sp.publisher_id in ^pub_bins and is_nil(s.deleted_at),
        distinct: true,
        limit: ^limit,
        offset: ^offset

    query =
      case sort do
        "title_desc" -> order_by(query, [s], desc: s.name)
        "year_asc" -> order_by(query, [s], asc_nulls_last: s.start_year, asc: s.name)
        "year_desc" -> order_by(query, [s], desc_nulls_last: s.start_year, asc: s.name)
        "added_asc" -> order_by(query, [s], asc: s.inserted_at)
        "added_desc" -> order_by(query, [s], desc: s.inserted_at)
        _ -> order_by(query, [s], asc: s.name)
      end

    Repo.all(query) |> attach_series_blurhashes(access)
  end

  def count_publisher_series(access, publisher_id) do
    pub_bins = publisher_id_bins(publisher_id)

    from(s in Access.series(access),
      join: sp in "series_publishers",
      on: sp.series_id == s.id,
      where: sp.publisher_id in ^pub_bins and is_nil(s.deleted_at),
      distinct: true
    )
    |> Repo.aggregate(:count, :id)
  end

  def list_publisher_books(publisher_id, opts \\ []) do
    type = Keyword.get(opts, :type, "standalone")
    sort = Keyword.get(opts, :sort, "title_asc")
    limit = Keyword.get(opts, :limit, 48)
    offset = Keyword.get(opts, :offset, 0)
    pub_bins = publisher_id_bins(publisher_id)

    query =
      from b in Access.books(access!(opts)),
        join: bp in "book_publishers",
        on: bp.book_id == b.id,
        where: bp.publisher_id in ^pub_bins and is_nil(b.deleted_at) and b.type == ^type,
        distinct: true,
        preload: [:cover, :series],
        limit: ^limit,
        offset: ^offset

    query =
      case sort do
        "title_desc" -> order_by(query, [b], desc: b.title)
        "year_asc" -> order_by(query, [b], asc_nulls_last: b.year, asc: b.title)
        "year_desc" -> order_by(query, [b], desc_nulls_last: b.year, asc: b.title)
        "added_asc" -> order_by(query, [b], asc: b.inserted_at)
        "added_desc" -> order_by(query, [b], desc: b.inserted_at)
        "issue_asc" -> order_by(query, [b], asc_nulls_last: b.issue_number, asc: b.title)
        "issue_desc" -> order_by(query, [b], desc_nulls_last: b.issue_number, asc: b.title)
        _ -> order_by(query, [b], asc: b.title)
      end

    query |> Repo.all() |> put_series_volume_counts(access!(opts))
  end

  def count_publisher_books(access, publisher_id, type) do
    pub_bins = publisher_id_bins(publisher_id)

    from(b in Access.books(access),
      join: bp in "book_publishers",
      on: bp.book_id == b.id,
      where: bp.publisher_id in ^pub_bins and is_nil(b.deleted_at) and b.type == ^type,
      distinct: true
    )
    |> Repo.aggregate(:count, :id)
  end

  def list_publishers(access) do
    from(p in visible_publishers(access),
      where: is_nil(p.canonical_publisher_id) and not p.hidden,
      order_by: [asc: p.name]
    )
    |> Repo.all()
  end

  def list_all_publishers do
    from(p in Publisher, where: is_nil(p.canonical_publisher_id) and not p.hidden, order_by: [asc: p.name])
    |> Repo.all()
  end

  def list_all_publishers_admin(opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    page = Keyword.get(opts, :page, 1)
    search = Keyword.get(opts, :search, "")

    base =
      if search != "" do
        term = "%#{search}%"
        from(p in Publisher, where: ilike(p.name, ^term), order_by: [asc: p.name])
      else
        from(p in Publisher, order_by: [asc: p.name])
      end

    total = Repo.aggregate(base, :count, :id)

    items =
      Repo.all(from p in base, limit: ^limit, offset: ^((page - 1) * limit))
      |> Repo.preload(:canonical)

    {items, total}
  end

  def toggle_publisher_hidden(publisher_id) do
    pub = Repo.get!(Publisher, publisher_id)

    pub
    |> Publisher.changeset(%{hidden: !pub.hidden})
    |> Repo.update()
  end

  def list_publishers_with_aliases do
    from(p in Publisher,
      where: not is_nil(p.canonical_publisher_id),
      preload: :canonical,
      order_by: [asc: p.name]
    )
    |> Repo.all()
  end

  def merge_publishers(source_id, target_id) when source_id == target_id,
    do: {:error, :same_publisher}

  def merge_publishers(source_id, target_id) do
    source_bin = Ecto.UUID.dump!(source_id)
    target_bin = Ecto.UUID.dump!(target_id)

    Repo.transaction(fn ->
      book_ids =
        from(bp in "book_publishers", where: bp.publisher_id == ^source_bin, select: bp.book_id)
        |> Repo.all()

      if book_ids != [] do
        Repo.insert_all(
          "book_publishers",
          Enum.map(book_ids, &%{book_id: &1, publisher_id: target_bin}),
          on_conflict: :nothing
        )
      end

      series_ids =
        from(sp in "series_publishers",
          where: sp.publisher_id == ^source_bin,
          select: sp.series_id
        )
        |> Repo.all()

      if series_ids != [] do
        Repo.insert_all(
          "series_publishers",
          Enum.map(series_ids, &%{series_id: &1, publisher_id: target_bin}),
          on_conflict: :nothing
        )
      end

      from(bp in "book_publishers", where: bp.publisher_id == ^source_bin) |> Repo.delete_all()
      from(sp in "series_publishers", where: sp.publisher_id == ^source_bin) |> Repo.delete_all()
      Repo.get!(Publisher, source_id) |> Repo.delete!()
    end)
  end

  # Canonical, non-hidden publishers with at least one live book `access` can
  # see, credited directly or through an alias.
  defp listed_publishers(access) do
    with_books =
      from(bp in "book_publishers",
        join: b in ^Access.books(access),
        on: b.id == bp.book_id and is_nil(b.deleted_at),
        select: type(bp.publisher_id, :binary_id)
      )

    masters =
      from(p in Publisher,
        where: p.id in subquery(with_books) and not is_nil(p.canonical_publisher_id),
        select: p.canonical_publisher_id
      )

    from(p in Publisher,
      where: is_nil(p.canonical_publisher_id) and not p.hidden,
      where: p.id in subquery(with_books) or p.id in subquery(masters)
    )
  end

  def list_publishers_with_books(access) do
    from(p in listed_publishers(access), order_by: [asc: p.name]) |> Repo.all()
  end

  def count_publishers(access) do
    listed_publishers(access) |> Repo.aggregate(:count, :id)
  end

  def list_publishers_paginated(opts \\ []) do
    limit = Keyword.get(opts, :limit, 24)
    offset = Keyword.get(opts, :offset, 0)

    from(p in listed_publishers(access!(opts)),
      order_by: [asc: p.name],
      limit: ^limit,
      offset: ^offset
    )
    |> Repo.all()
  end

  def publisher_stats(_access, publisher_ids) when publisher_ids == [], do: %{}

  def publisher_stats(access, publisher_ids) do
    alias_rows =
      from(p in Publisher,
        where: p.canonical_publisher_id in ^publisher_ids,
        select: {p.canonical_publisher_id, p.id}
      )
      |> Repo.all()

    id_to_master =
      publisher_ids
      |> Enum.into(%{}, &{&1, &1})
      |> Map.merge(Map.new(alias_rows, fn {master, alias_id} -> {alias_id, master} end))

    all_bins = Map.keys(id_to_master) |> Enum.map(&Ecto.UUID.dump!/1)

    sum_by_master = fn rows ->
      Enum.reduce(rows, %{}, fn {raw_id, count}, acc ->
        master_id = Map.get(id_to_master, Ecto.UUID.cast!(raw_id))
        Map.update(acc, master_id, count, &(&1 + count))
      end)
    end

    series_counts =
      from(sp in "series_publishers",
        join: s in subquery(Access.series(access)),
        on: s.id == sp.series_id,
        where: sp.publisher_id in ^all_bins and is_nil(s.deleted_at),
        group_by: sp.publisher_id,
        select: {sp.publisher_id, count(s.id)}
      )
      |> Repo.all()
      |> sum_by_master.()

    books_counts =
      from(bp in "book_publishers",
        join: b in ^Access.books(access),
        on: b.id == bp.book_id,
        where: bp.publisher_id in ^all_bins and is_nil(b.deleted_at) and b.type == "standalone",
        group_by: bp.publisher_id,
        select: {bp.publisher_id, count(b.id)}
      )
      |> Repo.all()
      |> sum_by_master.()

    issues_counts =
      from(bp in "book_publishers",
        join: b in ^Access.books(access),
        on: b.id == bp.book_id,
        where: bp.publisher_id in ^all_bins and is_nil(b.deleted_at) and b.type == "issue",
        group_by: bp.publisher_id,
        select: {bp.publisher_id, count(b.id)}
      )
      |> Repo.all()
      |> sum_by_master.()

    Enum.into(publisher_ids, %{}, fn id ->
      {id,
       %{
         series_count: Map.get(series_counts, id, 0),
         books_count: Map.get(books_counts, id, 0),
         issues_count: Map.get(issues_counts, id, 0)
       }}
    end)
  end

  def publisher_sample_covers(_access, publisher_ids) when publisher_ids == [], do: %{}

  def publisher_sample_covers(access, publisher_ids) do
    alias_rows =
      from(p in Publisher,
        where: p.canonical_publisher_id in ^publisher_ids,
        select: {p.canonical_publisher_id, p.id}
      )
      |> Repo.all()

    id_to_master =
      publisher_ids
      |> Enum.into(%{}, &{&1, &1})
      |> Map.merge(Map.new(alias_rows, fn {master, alias_id} -> {alias_id, master} end))

    all_bins = Map.keys(id_to_master) |> Enum.map(&Ecto.UUID.dump!/1)

    from(bp in "book_publishers",
      join: b in ^Access.books(access),
      on: b.id == bp.book_id,
      join: c in BookCover,
      on: c.book_id == b.id and c.main,
      where: bp.publisher_id in ^all_bins and is_nil(b.deleted_at),
      select: {bp.publisher_id, bp.book_id, c.blurhash}
    )
    |> Repo.all()
    |> Enum.group_by(
      fn {pub_id, _, _} -> Map.get(id_to_master, Ecto.UUID.cast!(pub_id)) end,
      fn {_, book_id, blurhash} -> {Ecto.UUID.cast!(book_id), blurhash} end
    )
    |> Enum.into(%{}, fn {master_id, covers} ->
      {master_id, covers |> Enum.uniq_by(&elem(&1, 0)) |> Enum.sort_by(&elem(&1, 0)) |> Enum.take(5)}
    end)
  end

  def get_or_create_publisher(name) do
    case Repo.get_by(Publisher, name: name) do
      nil ->
        %Publisher{}
        |> Publisher.changeset(%{name: name})
        |> Repo.insert()

      publisher ->
        {:ok, publisher}
    end
  end

  def link_publisher_to_book(book_id, publisher_id) do
    Repo.insert_all(
      "book_publishers",
      [%{book_id: Ecto.UUID.dump!(book_id), publisher_id: Ecto.UUID.dump!(publisher_id)}],
      on_conflict: :nothing
    )

    :ok
  end

  @doc """
  Makes `publisher_id` the book's publisher as a file states it: a no-op when
  the book already lists it (keeping any co-publishers), otherwise it replaces
  the book's publishers.
  """
  def set_book_publisher(book_id, publisher_id) do
    book_bin = Ecto.UUID.dump!(book_id)
    publisher_bin = Ecto.UUID.dump!(publisher_id)
    linked = from(bp in "book_publishers", where: bp.book_id == ^book_bin)

    unless Repo.exists?(where(linked, [bp], bp.publisher_id == ^publisher_bin)) do
      Repo.transaction(fn ->
        Repo.delete_all(linked)
        link_publisher_to_book(book_id, publisher_id)
      end)
    end

    :ok
  end

  @doc "Replaces a series' alternative names with `names` (`[%{name, lang, external_id}]`)."
  def replace_series_alternative_names(series_id, names) do
    now = NaiveDateTime.utc_now(:second)

    rows =
      names
      |> Enum.uniq_by(& &1.name)
      |> Enum.map(fn n ->
        %{
          id: Ecto.UUID.generate(),
          series_id: series_id,
          name: n.name,
          lang: n[:lang] || "en",
          external_id: n[:external_id],
          inserted_at: now,
          updated_at: now
        }
      end)

    Repo.transaction(fn ->
      Repo.delete_all(from(a in Stashix.Library.SeriesAlternativeName, where: a.series_id == ^series_id))
      Repo.insert_all(Stashix.Library.SeriesAlternativeName, rows)
    end)
  end

  @doc "The imprint `name` of the named publisher, creating both if needed."
  def get_or_create_imprint(publisher_name, name) do
    with {:ok, publisher} <- get_or_create_publisher(publisher_name) do
      Repo.insert(%Stashix.Library.Imprint{publisher_id: publisher.id, name: name},
        on_conflict: :nothing,
        conflict_target: [:publisher_id, :name]
      )

      case Repo.get_by(Stashix.Library.Imprint, publisher_id: publisher.id, name: name) do
        nil -> {:error, :not_found}
        imprint -> {:ok, imprint}
      end
    end
  end

  def link_publisher_to_series(series_id, publisher_id) do
    Repo.insert_all(
      "series_publishers",
      [%{series_id: Ecto.UUID.dump!(series_id), publisher_id: Ecto.UUID.dump!(publisher_id)}],
      on_conflict: :nothing
    )

    :ok
  end

  @doc "Unique publishers across all non-deleted books in a series, ordered by name. Aliases are resolved to their canonical."
  def series_book_publishers(series_id) do
    from(p in Publisher,
      join: bp in "book_publishers",
      on: bp.publisher_id == p.id,
      join: b in Book,
      on: b.id == bp.book_id,
      where: b.series_id == ^series_id and is_nil(b.deleted_at),
      distinct: true
    )
    |> Repo.all()
    |> resolve_publisher_aliases()
  end

  # Replaces any alias publishers with their canonical. Deduplicates and sorts by name.
  defp resolve_publisher_aliases([]), do: []

  defp resolve_publisher_aliases(publishers) do
    alias_ids =
      publishers |> Enum.map(& &1.canonical_publisher_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    canonicals =
      if alias_ids == [],
        do: %{},
        else: from(p in Publisher, where: p.id in ^alias_ids) |> Repo.all() |> Map.new(&{&1.id, &1})

    publishers
    |> Enum.map(fn p ->
      if p.canonical_publisher_id, do: Map.get(canonicals, p.canonical_publisher_id, p), else: p
    end)
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(& &1.name)
  end

  @doc """
  Preview of what `set_series_age_rating/3` would do without executing it.

  Returns `%{affected: [%{book: map, from: atom, to: atom}], unchanged: integer}`.
  """
  def push_age_rating_preview(series_id, rating, mode) when mode in [:replace, :fill] do
    target = String.to_existing_atom(rating)

    books =
      from(b in Book,
        where: b.series_id == ^series_id and is_nil(b.deleted_at) and not_locked(b, "age_rating"),
        order_by: [asc: b.issue_number],
        select: %{id: b.id, title: b.title, issue_number: b.issue_number, age_rating: b.age_rating}
      )
      |> Repo.all()

    affected =
      Enum.flat_map(books, fn book ->
        current = book.age_rating || :unknown

        will_change? =
          case mode do
            :replace -> current != target
            :fill -> current in [:unknown, nil] and target != :unknown
          end

        if will_change?,
          do: [%{book: book, from: current, to: target}],
          else: []
      end)

    %{affected: affected, unchanged: length(books) - length(affected)}
  end

  @doc """
  Preview of what `push_publishers_to_books/3` would do without executing it.

  `publisher_ids` is the list of publisher UUIDs to push (may differ from the
  series' saved publishers when called with unsaved form state).

  Returns `%{affected: [%{book: book, from: pubs, to: pubs}], unchanged: integer}`.
  """
  def push_publishers_preview(series_id, publisher_ids, mode) when mode in [:replace, :merge, :fill] do
    target_pubs =
      from(p in Publisher, where: p.id in ^publisher_ids) |> Repo.all() |> resolve_publisher_aliases()

    target_pub_ids = MapSet.new(target_pubs, & &1.id)

    books =
      from(b in Book,
        where: b.series_id == ^series_id and is_nil(b.deleted_at) and not_locked(b, "publisher"),
        order_by: [asc: b.issue_number],
        preload: :publishers
      )
      |> Repo.all()

    affected =
      Enum.flat_map(books, fn book ->
        resolved_from = resolve_publisher_aliases(book.publishers)
        book_pub_ids = MapSet.new(resolved_from, & &1.id)

        case mode do
          :replace ->
            if book_pub_ids == target_pub_ids,
              do: [],
              else: [%{book: book, from: resolved_from, to: target_pubs}]

          :merge ->
            missing = Enum.reject(target_pubs, &MapSet.member?(book_pub_ids, &1.id))

            if missing == [],
              do: [],
              else: [%{book: book, from: resolved_from, to: Enum.sort_by(resolved_from ++ missing, & &1.name)}]

          :fill ->
            if resolved_from == [],
              do: [%{book: book, from: [], to: target_pubs}],
              else: []
        end
      end)

    %{affected: affected, unchanged: length(books) - length(affected)}
  end

  @doc """
  Pushes a given list of publishers to all non-deleted books in the series.

  `publisher_ids` is the list of publisher UUIDs to push (may differ from the
  series' saved publishers when called with unsaved form state).

  Modes:
    * `:replace` - remove each book's current publishers and replace with the given publishers
    * `:merge`   - add the given publishers to each book, keeping existing ones
    * `:fill`    - only update books that have no publisher set

  Returns `{:ok, count}` where `count` is the number of books affected.
  """
  def push_publishers_to_books(series_id, publisher_ids, mode) when mode in [:replace, :merge, :fill] do
    publisher_bins =
      from(p in Publisher, where: p.id in ^publisher_ids)
      |> Repo.all()
      |> resolve_publisher_aliases()
      |> Enum.map(&Ecto.UUID.dump!(&1.id))

    series_bin = Ecto.UUID.dump!(series_id)

    if publisher_bins == [] do
      {:ok, []}
    else
      result =
        Repo.transaction(fn ->
          # Sync the series record to match what's being pushed.
          from(sp in "series_publishers", where: sp.series_id == ^series_bin) |> Repo.delete_all()

          Repo.insert_all(
            "series_publishers",
            Enum.map(publisher_bins, &%{series_id: series_bin, publisher_id: &1}),
            on_conflict: :nothing
          )

          book_bins =
            from(b in Book,
              where: b.series_id == ^series_id and is_nil(b.deleted_at) and not_locked(b, "publisher"),
              select: b.id
            )
            |> Repo.all()
            |> Enum.map(&Ecto.UUID.dump!/1)

          do_push_publishers(book_bins, publisher_bins, mode)
        end)

      case result do
        {:ok, affected_bins} -> {:ok, Enum.map(affected_bins, &Ecto.UUID.load!/1)}
        err -> err
      end
    end
  end

  defp do_push_publishers([], _pub_bins, _mode), do: []

  defp do_push_publishers(book_bins, pub_bins, :replace) do
    from(bp in "book_publishers", where: bp.book_id in ^book_bins) |> Repo.delete_all()
    pairs = for b <- book_bins, p <- pub_bins, do: %{book_id: b, publisher_id: p}
    Repo.insert_all("book_publishers", pairs, on_conflict: :nothing)
    book_bins
  end

  defp do_push_publishers(book_bins, pub_bins, :merge) do
    pairs = for b <- book_bins, p <- pub_bins, do: %{book_id: b, publisher_id: p}
    Repo.insert_all("book_publishers", pairs, on_conflict: :nothing)
    book_bins
  end

  defp do_push_publishers(book_bins, pub_bins, :fill) do
    books_with_publishers =
      from(bp in "book_publishers", where: bp.book_id in ^book_bins, select: bp.book_id, distinct: true)
      |> Repo.all()
      |> MapSet.new()

    empty_bins = Enum.reject(book_bins, &MapSet.member?(books_with_publishers, &1))

    if empty_bins != [] do
      pairs = for b <- empty_bins, p <- pub_bins, do: %{book_id: b, publisher_id: p}
      Repo.insert_all("book_publishers", pairs, on_conflict: :nothing)
    end

    empty_bins
  end

  def update_book(book, attrs) do
    {publisher_ids, book_attrs} = Map.pop(attrs, "publisher_ids")

    changeset = Book.changeset(book, book_attrs)

    changeset =
      if publisher_ids do
        ids = Enum.reject(publisher_ids, &(&1 == ""))
        publishers = Repo.all(from p in Publisher, where: p.id in ^ids)
        Ecto.Changeset.put_assoc(changeset, :publishers, publishers)
      else
        changeset
      end

    Repo.update(changeset)
  end

  def load_books_cache(library_id) do
    from(bf in BookFile,
      join: b in Book,
      on: b.id == bf.book_id,
      where: b.library_id == ^library_id,
      select:
        {bf.path,
         %{
           last_modified: bf.last_modified,
           deleted_at: bf.deleted_at,
           file_hash: bf.file_hash,
           updated_at: bf.updated_at
         }}
    )
    |> Repo.all()
    |> Map.new()
  end

  def get_book_by_path(path) do
    case from(bf in BookFile, where: bf.path == ^path, select: bf.book_id, limit: 1)
         |> Repo.one() do
      nil -> nil
      book_id -> Repo.get(Book, book_id)
    end
  end

  def get_book_by_hash(hash) do
    case from(bf in BookFile,
           where: bf.file_hash == ^hash and is_nil(bf.deleted_at),
           select: bf.book_id,
           limit: 1
         )
         |> Repo.one() do
      nil -> nil
      book_id -> Repo.get(Book, book_id)
    end
  end

  @doc "Stores a cover's blurhash (backfill); nil leaves it unset."
  def set_cover_blurhash(_cover_id, nil), do: :ok

  def set_cover_blurhash(cover_id, blurhash) do
    Repo.update_all(from(bc in BookCover, where: bc.id == ^cover_id), set: [blurhash: blurhash])
    :ok
  end

  def list_covers_without_blurhash do
    from(bc in BookCover,
      join: b in Book,
      on: b.id == bc.book_id,
      where: is_nil(bc.blurhash) and not is_nil(bc.path),
      select: {bc.id, bc.path}
    )
    |> Repo.all()
  end

  @doc """
  Blurhash of the cover each series' card shows: its folder cover when the
  user may see it (S8: every book of the series visible), else its first
  visible issue's. Three queries for the whole page, none per card.
  """
  def series_cover_blurhash_map(_access, []), do: %{}

  def series_cover_blurhash_map(access, series_ids) do
    folder =
      from(c in SeriesCover, where: c.main and c.series_id in ^series_ids, select: {c.series_id, c.blurhash})
      |> Repo.all()
      |> Map.new()

    folder = Map.drop(folder, series_with_hidden_books(access, Map.keys(folder)))

    issue_ids = series_ids -- Map.keys(folder)
    Map.merge(first_issue_blurhash_map(access, issue_ids), folder)
  end

  # Ids of the given series holding a live book `access` can't see.
  defp series_with_hidden_books(%Access{all?: true}, _series_ids), do: []
  defp series_with_hidden_books(_access, []), do: []

  defp series_with_hidden_books(access, series_ids) do
    visible = from(b in Access.books(access), select: b.id)

    from(b in Book,
      where: b.series_id in ^series_ids and is_nil(b.deleted_at) and b.id not in subquery(visible),
      distinct: true,
      select: b.series_id
    )
    |> Repo.all()
  end

  defp first_issue_blurhash_map(_access, []), do: %{}

  defp first_issue_blurhash_map(access, series_ids) do
    from(bc in BookCover,
      join: b in ^Access.books(access),
      on: b.id == bc.book_id and is_nil(b.deleted_at),
      where: bc.main and b.series_id in ^series_ids,
      distinct: [asc: b.series_id],
      order_by: [asc: b.series_id, asc_nulls_last: b.issue_number, asc: b.inserted_at],
      select: {b.series_id, bc.blurhash}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp attach_series_blurhashes([], _access), do: []

  defp attach_series_blurhashes(series, access) do
    ids = Enum.map(series, & &1.id)
    bh_map = series_cover_blurhash_map(access, ids)
    stack_map = series_stack_map(access, ids)
    adult_ids = series_with_adult_books(access, ids)

    Enum.map(series, fn s ->
      %{
        s
        | cover_blurhash: Map.get(bh_map, s.id),
          stack_book_ids: Map.get(stack_map, s.id, []),
          has_adult: s.adult or MapSet.member?(adult_ids, s.id)
      }
    end)
  end

  # Ids of the given series holding a book the user may see that is for adults.
  defp series_with_adult_books(access, series_ids) do
    from(b in Access.books(access),
      where:
        b.series_id in ^series_ids and is_nil(b.deleted_at) and
          (b.adult or b.age_rating in ^Book.adult_ratings()),
      distinct: true,
      select: b.series_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc "Ids of up to `count` books the user may see that have a cover, picked at random."
  def random_cover_book_ids(access, count) do
    from(bc in BookCover,
      join: b in ^Access.books(access),
      on: b.id == bc.book_id and is_nil(b.deleted_at),
      where: bc.main and not is_nil(bc.path),
      order_by: fragment("RANDOM()"),
      limit: ^count,
      select: b.id
    )
    |> Repo.all()
  end

  @doc """
  For each series, the ids of its second and third issues that have a cover
  (the first is the series cover itself), in reading order.
  """
  def series_stack_map(_access, []), do: %{}

  def series_stack_map(access, series_ids) do
    ranked =
      from bc in BookCover,
        join: b in ^Access.books(access),
        on: b.id == bc.book_id and is_nil(b.deleted_at),
        where: bc.main and b.series_id in ^series_ids and not is_nil(bc.path),
        select: %{
          book_id: b.id,
          series_id: b.series_id,
          rank:
            over(row_number(),
              partition_by: b.series_id,
              order_by: [asc_nulls_last: b.issue_number, asc: b.inserted_at]
            )
        }

    from(r in subquery(ranked),
      where: r.rank in [2, 3],
      order_by: [asc: r.rank],
      select: {r.series_id, r.book_id}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  def list_user_permissions(user_id) do
    from(p in LibraryPermission, where: p.user_id == ^user_id)
    |> Repo.all()
    |> Map.new(&{&1.library_id, &1})
  end

  def set_library_permission(attrs) do
    result =
      case Repo.get_by(LibraryPermission,
             user_id: attrs[:user_id],
             library_id: attrs[:library_id]
           ) do
        nil ->
          %LibraryPermission{}
          |> LibraryPermission.changeset(attrs)
          |> Repo.insert()

        permission ->
          permission
          |> LibraryPermission.changeset(attrs)
          |> Repo.update()
      end

    # Open LiveViews hold the access computed at mount; make them remount.
    with {:ok, permission} <- result do
      Stashix.Accounts.disconnect_sessions(permission.user_id)
      {:ok, permission}
    end
  end

  def count_books(access, library_id) do
    SummaryCache.fetch({:count_books, access, library_id}, fn ->
      Repo.aggregate(
        from(b in Access.books(access),
          where: b.library_id == ^library_id and is_nil(b.deleted_at) and b.type == "standalone"
        ),
        :count,
        :id
      )
    end)
  end

  def count_series(access, library_id) do
    SummaryCache.fetch({:count_series, access, library_id}, fn ->
      Repo.aggregate(
        from(s in Access.series(access), where: s.library_id == ^library_id and is_nil(s.deleted_at)),
        :count,
        :id
      )
    end)
  end

  def count_issues(access, library_id) do
    SummaryCache.fetch({:count_issues, access, library_id}, fn ->
      Repo.aggregate(
        from(b in Access.books(access),
          where: b.library_id == ^library_id and is_nil(b.deleted_at) and b.type == "issue"
        ),
        :count,
        :id
      )
    end)
  end

  @doc """
  Files of the series' visible, non-deleted books, in reading order (a book
  with several formats keeps them together), each with its `:book` loaded.
  """
  def series_files(access, series_id) do
    files_query = from(bf in BookFile, where: is_nil(bf.deleted_at), order_by: [asc: bf.format])

    from(b in Access.books(access), where: b.series_id == ^series_id and is_nil(b.deleted_at))
    |> Repo.all()
    |> Repo.preload(files: files_query)
    |> sort_reading_order()
    |> Enum.flat_map(fn book -> Enum.map(book.files, &%{&1 | book: book}) end)
  end

  @doc """
  The formats the series' visible issues come in: per format, how many issues
  have a file in it and those files' total size.
  """
  def series_file_formats(access, series_id) do
    from(bf in BookFile,
      join: b in ^Access.books(access),
      on: b.id == bf.book_id,
      where: b.series_id == ^series_id and is_nil(b.deleted_at) and is_nil(bf.deleted_at),
      group_by: bf.format,
      order_by: bf.format,
      select: %{format: bf.format, issues: count(bf.book_id, :distinct), size: sum(bf.file_size)}
    )
    |> Repo.all()
    |> Enum.map(fn row -> %{row | size: to_integer(row.size)} end)
  end

  defp to_integer(nil), do: 0
  defp to_integer(%Decimal{} = d), do: Decimal.to_integer(d)
  defp to_integer(n), do: n

  def total_size_for_series(access, series_id) do
    from(bf in BookFile,
      join: b in ^Access.books(access),
      on: b.id == bf.book_id,
      where: b.series_id == ^series_id and is_nil(b.deleted_at) and is_nil(bf.deleted_at)
    )
    |> Repo.aggregate(:sum, :file_size)
    |> to_integer()
  end

  def total_size(access, library_id) do
    SummaryCache.fetch({:total_size, access, library_id}, fn ->
      result =
        from(bf in BookFile,
          join: b in ^Access.books(access),
          on: b.id == bf.book_id,
          where: b.library_id == ^library_id and is_nil(b.deleted_at) and is_nil(bf.deleted_at)
        )
        |> Repo.aggregate(:sum, :file_size)

      case result do
        nil -> 0
        %Decimal{} = d -> Decimal.to_integer(d)
        n -> n
      end
    end)
  end

  # The recent_* functions take a library id, or nil for every library the
  # access allows.
  def recent_books(access, library_id, limit \\ 10, type \\ nil) do
    query =
      from b in Access.books(access),
        where: is_nil(b.deleted_at),
        # A Calibre book was added when Calibre says, not when it was synced.
        order_by: [desc: fragment("coalesce(?, ?)", b.added_at, b.inserted_at)],
        limit: ^limit,
        preload: [:cover, :series]

    query = in_library(query, library_id)

    query =
      if type, do: where(query, [b], b.type == ^type), else: query

    Repo.all(query)
  end

  def recent_series(access, library_id, limit \\ 10) do
    from(s in Access.series(access),
      left_join: b in ^Access.books(access),
      on: b.series_id == s.id and is_nil(b.deleted_at),
      where: is_nil(s.deleted_at),
      group_by: s.id,
      order_by: [desc: s.inserted_at],
      limit: ^limit,
      select: %{s | issue_count: count(b.id)}
    )
    |> in_library(library_id)
    |> Repo.all()
    |> attach_series_blurhashes(access)
  end

  def recent_issues(access, library_id, limit \\ 10) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at) and b.type == "issue",
      order_by: [desc: b.inserted_at],
      limit: ^limit,
      preload: [:cover]
    )
    |> in_library(library_id)
    |> Repo.all()
    |> put_series_volume_counts(access)
  end

  defp in_library(query, nil), do: query
  defp in_library(query, library_id), do: where(query, [x], x.library_id == ^library_id)

  def mark_orphaned_books(library_id, scanned_paths) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    from(bf in BookFile,
      join: b in Book,
      on: b.id == bf.book_id,
      where: b.library_id == ^library_id and is_nil(bf.deleted_at) and bf.path not in ^scanned_paths
    )
    |> Repo.update_all(set: [deleted_at: now])

    active_book_ids = from(bf in BookFile, where: is_nil(bf.deleted_at), select: bf.book_id)

    from(b in Book,
      where:
        b.library_id == ^library_id and is_nil(b.deleted_at) and
          b.id not in subquery(active_book_ids)
    )
    |> Repo.update_all(set: [deleted_at: now])
  end

  def mark_orphaned_series_books(series_id, scanned_paths) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    from(bf in BookFile,
      join: b in Book,
      on: b.id == bf.book_id,
      where: b.series_id == ^series_id and is_nil(bf.deleted_at) and bf.path not in ^scanned_paths
    )
    |> Repo.update_all(set: [deleted_at: now])

    active_book_ids = from(bf in BookFile, where: is_nil(bf.deleted_at), select: bf.book_id)

    from(b in Book,
      where:
        b.series_id == ^series_id and is_nil(b.deleted_at) and
          b.id not in subquery(active_book_ids)
    )
    |> Repo.update_all(set: [deleted_at: now])
  end

  def mark_empty_series_deleted(library_id) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    active_series_ids =
      from(b in Book,
        where: not is_nil(b.series_id) and is_nil(b.deleted_at),
        select: b.series_id,
        distinct: true
      )

    from(s in Series,
      where:
        s.library_id == ^library_id and is_nil(s.deleted_at) and
          s.id not in subquery(active_series_ids)
    )
    |> Repo.update_all(set: [deleted_at: now])
  end

  def list_all_issues(opts \\ []) do
    limit = Keyword.get(opts, :limit, 48)
    offset = Keyword.get(opts, :offset, 0)
    sort = Keyword.get(opts, :sort, "title_asc")
    library_id = Keyword.get(opts, :library_id)

    query =
      from b in Access.books(access!(opts)),
        left_join: s in assoc(b, :series),
        left_join: c in assoc(b, :cover),
        where: is_nil(b.deleted_at) and b.type == "issue",
        limit: ^limit,
        offset: ^offset,
        preload: [series: s, cover: c]

    query = if library_id, do: where(query, [b], b.library_id == ^library_id), else: query

    query =
      case sort do
        "title_desc" ->
          order_by(
            query,
            [b, s],
            fragment(
              "COALESCE(?, ?) DESC NULLS LAST, ? ASC NULLS LAST, ? DESC",
              s.name,
              b.title,
              b.issue_number,
              b.title
            )
          )

        "year_asc" ->
          order_by(
            query,
            [b, s],
            fragment(
              "? ASC NULLS LAST, COALESCE(?, ?) ASC NULLS LAST, ? ASC NULLS LAST",
              s.start_year,
              s.name,
              b.title,
              b.issue_number
            )
          )

        "year_desc" ->
          order_by(
            query,
            [b, s],
            fragment(
              "? DESC NULLS LAST, COALESCE(?, ?) ASC NULLS LAST, ? ASC NULLS LAST",
              s.start_year,
              s.name,
              b.title,
              b.issue_number
            )
          )

        "added_asc" ->
          order_by(
            query,
            [b, s],
            fragment(
              "COALESCE(?, ?) ASC NULLS LAST, ? ASC NULLS LAST",
              s.inserted_at,
              b.inserted_at,
              b.issue_number
            )
          )

        "added_desc" ->
          order_by(
            query,
            [b, s],
            fragment(
              "COALESCE(?, ?) DESC NULLS LAST, ? ASC NULLS LAST",
              s.inserted_at,
              b.inserted_at,
              b.issue_number
            )
          )

        "issue_asc" ->
          order_by(
            query,
            [b, s],
            fragment(
              "COALESCE(?, ?) ASC NULLS LAST, ? ASC NULLS LAST",
              s.name,
              b.title,
              b.issue_number
            )
          )

        "issue_desc" ->
          order_by(
            query,
            [b, s],
            fragment(
              "COALESCE(?, ?) ASC NULLS LAST, ? DESC NULLS LAST",
              s.name,
              b.title,
              b.issue_number
            )
          )

        _ ->
          order_by(
            query,
            [b, s],
            fragment(
              "COALESCE(?, ?) ASC NULLS LAST, ? ASC NULLS LAST, ? ASC",
              s.name,
              b.title,
              b.issue_number,
              b.title
            )
          )
      end

    query |> Repo.all() |> put_series_volume_counts(access!(opts))
  end

  def list_series_for_issues(opts \\ []) do
    limit = Keyword.get(opts, :limit, 12)
    offset = Keyword.get(opts, :offset, 0)
    sort = Keyword.get(opts, :sort, "title_asc")
    library_id = Keyword.get(opts, :library_id)
    access = access!(opts)

    query =
      from s in Series,
        where: is_nil(s.deleted_at) and s.id in subquery(series_with_issues(access)),
        limit: ^limit,
        offset: ^offset

    query = if library_id, do: where(query, [s], s.library_id == ^library_id), else: query

    query =
      case sort do
        "title_desc" -> order_by(query, [s], desc: s.name)
        "year_asc" -> order_by(query, [s], asc_nulls_last: s.start_year, asc: s.name)
        "year_desc" -> order_by(query, [s], desc_nulls_last: s.start_year, asc: s.name)
        "added_asc" -> order_by(query, [s], asc: s.inserted_at)
        "added_desc" -> order_by(query, [s], desc: s.inserted_at)
        _ -> order_by(query, [s], asc: s.name)
      end

    issues_query =
      from b in Access.books(access),
        where: is_nil(b.deleted_at) and b.type == "issue",
        order_by: [asc_nulls_last: b.issue_number, asc: b.title]

    Repo.all(query) |> Repo.preload(books: {issues_query, [:cover]})
  end

  def count_series_for_issues(opts \\ []) do
    library_id = Keyword.get(opts, :library_id)

    query =
      from s in Series,
        where: is_nil(s.deleted_at) and s.id in subquery(series_with_issues(access!(opts)))

    query = if library_id, do: where(query, [s], s.library_id == ^library_id), else: query
    Repo.aggregate(query, :count, :id)
  end

  defp series_with_issues(access) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at) and b.type == "issue" and not is_nil(b.series_id),
      select: b.series_id
    )
  end

  def list_ungrouped_issues(opts \\ []) do
    library_id = Keyword.get(opts, :library_id)

    query =
      from b in Access.books(access!(opts)),
        where: is_nil(b.deleted_at) and b.type == "issue" and is_nil(b.series_id),
        order_by: [asc: b.title],
        preload: [:cover]

    query = if library_id, do: where(query, [b], b.library_id == ^library_id), else: query
    Repo.all(query)
  end

  def list_all_books(opts \\ []) do
    limit = Keyword.get(opts, :limit, 48)
    offset = Keyword.get(opts, :offset, 0)
    sort = Keyword.get(opts, :sort, "title_asc")
    type = Keyword.get(opts, :type)
    library_id = Keyword.get(opts, :library_id)

    query =
      from b in Access.books(access!(opts)),
        where: is_nil(b.deleted_at),
        preload: [:cover, :series],
        limit: ^limit,
        offset: ^offset

    query = if type, do: where(query, [b], b.type == ^type), else: query
    query = if library_id, do: where(query, [b], b.library_id == ^library_id), else: query

    query |> order_books(sort) |> Repo.all()
  end

  # Book list orders. Titles sort by `sort_title` when a book has one
  # (Calibre's "Hobbit, The"), dates added by `added_at` (Calibre's date)
  # before the row's own, authors by the sort name of the book's first writer
  # alphabetically ("Herbert, Frank").
  defp order_books(query, sort) do
    case sort do
      "title_desc" ->
        order_by(query, [b], desc: fragment("coalesce(?, ?)", b.sort_title, b.title))

      "year_asc" ->
        order_by(query, [b], asc_nulls_last: b.year, asc: b.title)

      "year_desc" ->
        order_by(query, [b], desc_nulls_last: b.year, asc: b.title)

      "added_asc" ->
        order_by(query, [b], asc: fragment("coalesce(?, ?)", b.added_at, b.inserted_at))

      "added_desc" ->
        order_by(query, [b], desc: fragment("coalesce(?, ?)", b.added_at, b.inserted_at))

      "issue_asc" ->
        order_by(query, [b], asc_nulls_last: b.issue_number, asc: b.title)

      "issue_desc" ->
        order_by(query, [b], desc_nulls_last: b.issue_number, asc: b.title)

      "author_asc" ->
        order_by(query, [b],
          asc_nulls_last:
            fragment(
              "(SELECT min(coalesce(c.sort_name, c.name)) FROM book_credits bc JOIN creators c ON c.id = bc.creator_id WHERE bc.book_id = ? AND bc.role = 'Writer')",
              b.id
            ),
          asc: fragment("coalesce(?, ?)", b.sort_title, b.title),
          asc_nulls_last: b.issue_number
        )

      _ ->
        order_by(query, [b], asc: fragment("coalesce(?, ?)", b.sort_title, b.title))
    end
  end

  def count_all_books(opts \\ []) do
    type = Keyword.get(opts, :type)
    library_id = Keyword.get(opts, :library_id)
    access = access!(opts)

    SummaryCache.fetch({:count_all_books, access, type, library_id}, fn ->
      query = from b in Access.books(access), where: is_nil(b.deleted_at)
      query = if type, do: where(query, [b], b.type == ^type), else: query
      query = if library_id, do: where(query, [b], b.library_id == ^library_id), else: query

      Repo.aggregate(query, :count, :id)
    end)
  end

  def list_all_series(opts \\ []) do
    limit = Keyword.get(opts, :limit, 48)
    offset = Keyword.get(opts, :offset, 0)
    sort = Keyword.get(opts, :sort, "title_asc")
    library_id = Keyword.get(opts, :library_id)
    access = access!(opts)

    query =
      from s in Access.series(access),
        left_join: b in ^Access.books(access),
        on: b.series_id == s.id and is_nil(b.deleted_at),
        where: is_nil(s.deleted_at),
        group_by: s.id,
        select: %{s | issue_count: count(b.id)},
        limit: ^limit,
        offset: ^offset

    query = if library_id, do: where(query, [s], s.library_id == ^library_id), else: query

    query =
      case sort do
        "title_desc" -> order_by(query, [s], desc: s.name)
        "year_asc" -> order_by(query, [s], asc_nulls_last: s.start_year, asc: s.name)
        "year_desc" -> order_by(query, [s], desc_nulls_last: s.start_year, asc: s.name)
        "added_asc" -> order_by(query, [s], asc: s.inserted_at)
        "added_desc" -> order_by(query, [s], desc: s.inserted_at)
        _ -> order_by(query, [s], asc: s.name)
      end

    Repo.all(query) |> Repo.preload(:publishers) |> attach_series_blurhashes(access)
  end

  def count_all_series(opts \\ []) do
    library_id = Keyword.get(opts, :library_id)
    access = access!(opts)

    SummaryCache.fetch({:count_all_series, access, library_id}, fn ->
      query = from s in Access.series(access), where: is_nil(s.deleted_at)
      query = if library_id, do: where(query, [s], s.library_id == ^library_id), else: query

      Repo.aggregate(query, :count, :id)
    end)
  end

  def list_all_deleted_books do
    files_query = from(bf in BookFile, order_by: [asc: bf.format])

    from(b in Book,
      where: not is_nil(b.deleted_at),
      preload: [:series, :cover, :library, files: ^files_query],
      order_by: [desc: b.deleted_at]
    )
    |> Repo.all()
  end

  def list_all_deleted_series do
    from(s in Series,
      where: not is_nil(s.deleted_at),
      preload: [:library],
      order_by: [desc: s.deleted_at]
    )
    |> Repo.all()
  end

  def restore_book(book) do
    Repo.transaction(fn ->
      from(bf in BookFile, where: bf.book_id == ^book.id)
      |> Repo.update_all(set: [deleted_at: nil])

      book |> Book.changeset(%{deleted_at: nil}) |> Repo.update!()
    end)
    |> tap(fn _ -> SummaryCache.clear() end)
  end

  def restore_series(series) do
    Repo.transaction(fn ->
      book_ids =
        from(b in Book, where: b.series_id == ^series.id, select: b.id) |> Repo.all()

      from(bf in BookFile, where: bf.book_id in ^book_ids)
      |> Repo.update_all(set: [deleted_at: nil])

      from(b in Book, where: b.series_id == ^series.id and not is_nil(b.deleted_at))
      |> Repo.update_all(set: [deleted_at: nil])

      series |> Series.changeset(%{deleted_at: nil}) |> Repo.update!()
    end)
    |> tap(fn _ -> SummaryCache.clear() end)
  end

  def purge_book(book) do
    cover_paths =
      from(bc in BookCover, where: bc.book_id == ^book.id, select: bc.path) |> Repo.all()

    result =
      Repo.transaction(fn ->
        Repo.delete_all(from bc in BookCover, where: bc.book_id == ^book.id)
        Repo.delete!(book)
      end)

    if match?({:ok, _}, result), do: delete_cover_files(cover_paths)
    result
  end

  def purge_series(series) do
    book_ids = from(b in Book, where: b.series_id == ^series.id, select: b.id) |> Repo.all()

    cover_paths =
      from(bc in BookCover, where: bc.book_id in ^book_ids, select: bc.path) |> Repo.all()

    result =
      Repo.transaction(fn ->
        Repo.delete_all(from bc in BookCover, where: bc.book_id in ^book_ids)
        Repo.delete_all(from b in Book, where: b.id in ^book_ids)
        Repo.delete!(series)
      end)

    if match?({:ok, _}, result), do: delete_cover_files(cover_paths)
    result
  end

  def batch_restore_books(ids) do
    from(bf in BookFile, where: bf.book_id in ^ids)
    |> Repo.update_all(set: [deleted_at: nil])

    from(b in Book, where: b.id in ^ids)
    |> Repo.update_all(set: [deleted_at: nil])
    |> tap(fn _ -> SummaryCache.clear() end)
  end

  def batch_purge_books(ids) do
    cover_paths = from(bc in BookCover, where: bc.book_id in ^ids, select: bc.path) |> Repo.all()

    result =
      Repo.transaction(fn ->
        Repo.delete_all(from bc in BookCover, where: bc.book_id in ^ids)
        Repo.delete_all(from b in Book, where: b.id in ^ids)
      end)

    if match?({:ok, _}, result), do: delete_cover_files(cover_paths)
    result
  end

  def batch_restore_series(ids) do
    Repo.transaction(fn ->
      book_ids = from(b in Book, where: b.series_id in ^ids, select: b.id) |> Repo.all()

      from(bf in BookFile, where: bf.book_id in ^book_ids)
      |> Repo.update_all(set: [deleted_at: nil])

      from(b in Book, where: b.series_id in ^ids and not is_nil(b.deleted_at))
      |> Repo.update_all(set: [deleted_at: nil])

      from(s in Series, where: s.id in ^ids)
      |> Repo.update_all(set: [deleted_at: nil])
    end)
    |> tap(fn _ -> SummaryCache.clear() end)
  end

  def batch_purge_series(ids) do
    book_ids = from(b in Book, where: b.series_id in ^ids, select: b.id) |> Repo.all()

    cover_paths =
      from(bc in BookCover, where: bc.book_id in ^book_ids, select: bc.path) |> Repo.all()

    result =
      Repo.transaction(fn ->
        Repo.delete_all(from bc in BookCover, where: bc.book_id in ^book_ids)
        Repo.delete_all(from b in Book, where: b.id in ^book_ids)
        Repo.delete_all(from s in Series, where: s.id in ^ids)
      end)

    if match?({:ok, _}, result), do: delete_cover_files(cover_paths)
    result
  end

  # Busts the resize cache for every cover, but only removes files Stashix
  # made (under `:thumbnail_dir`); sidecar covers belong to the library.
  defp delete_cover_files(paths) do
    thumb_dir = Path.expand(Application.get_env(:stashix, :thumbnail_dir, "/tmp/stashix/thumbnails"))

    Enum.each(paths, fn path ->
      Stashix.Media.ImageResizer.bust_cache(path)
      if String.starts_with?(Path.expand(path), thumb_dir <> "/"), do: File.rm(path)
    end)
  end

  def delete_library(library) do
    book_ids =
      from(b in Book, where: b.library_id == ^library.id, select: b.id) |> Repo.all()

    cover_paths =
      from(bc in BookCover, where: bc.book_id in ^book_ids, select: bc.path) |> Repo.all()

    result =
      Repo.transaction(fn ->
        Repo.delete_all(from bc in BookCover, where: bc.book_id in ^book_ids)
        Repo.delete_all(from b in Book, where: b.library_id == ^library.id)
        Repo.delete_all(from s in Series, where: s.library_id == ^library.id)
        Repo.delete_all(from p in LibraryPermission, where: p.library_id == ^library.id)
        Repo.delete!(library)
      end)

    if match?({:ok, _}, result), do: delete_cover_files(cover_paths)
    result
  end

  # Stats queries (across the libraries `access` can see)

  def stats_books_by_year(access) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at) and not is_nil(b.year),
      group_by: b.year,
      order_by: b.year,
      select: {b.year, count(b.id)}
    )
    |> Repo.all()
  end

  def stats_books_by_type(access) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at),
      group_by: b.type,
      select: {b.type, count(b.id)}
    )
    |> Repo.all()
  end

  def stats_added_by_month(access) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at),
      group_by: fragment("to_char(?, 'YYYY-MM')", b.inserted_at),
      order_by: fragment("to_char(?, 'YYYY-MM')", b.inserted_at),
      select: {fragment("to_char(?, 'YYYY-MM')", b.inserted_at), count(b.id)}
    )
    |> Repo.all()
  end

  def stats_reading_progress(access, user_id) do
    total =
      from(b in Access.books(access), where: is_nil(b.deleted_at), select: count(b.id))
      |> Repo.one()

    if total == 0 do
      %{total: 0, unread: 0, in_progress: 0, completed: 0}
    else
      progress_rows =
        from(rp in ReadingProgress,
          join: b in ^Access.books(access),
          on: rp.book_id == b.id,
          where: rp.user_id == ^user_id and is_nil(b.deleted_at),
          select: rp.progression
        )
        |> Repo.all()

      in_progress = Enum.count(progress_rows, &(&1 > 0 and &1 < 1))
      completed = Enum.count(progress_rows, &(&1 >= 1))

      unread = total - in_progress - completed

      %{total: total, unread: unread, in_progress: in_progress, completed: completed}
    end
  end

  def stats_top_series(access, limit \\ 10) do
    from(s in Series,
      join: b in ^Access.books(access),
      on: b.series_id == s.id and is_nil(b.deleted_at),
      where: is_nil(s.deleted_at),
      group_by: [s.id, s.name],
      order_by: [desc: count(b.id)],
      limit: ^limit,
      select: {s.name, count(b.id)}
    )
    |> Repo.all()
  end

  def stats_series_by_format(access) do
    from(s in Access.series(access),
      where: is_nil(s.deleted_at) and not is_nil(s.format),
      group_by: s.format,
      select: {s.format, count(s.id)}
    )
    |> Repo.all()
  end

  def stats_file_size_by_publisher(access) do
    from(bf in BookFile,
      join: b in ^Access.books(access),
      on: bf.book_id == b.id and is_nil(b.deleted_at),
      join: bp in "book_publishers",
      on: bp.book_id == b.id,
      join: p in Publisher,
      on: p.id == bp.publisher_id and is_nil(p.canonical_publisher_id),
      where: is_nil(bf.deleted_at) and p.hidden == false,
      group_by: [p.id, p.name],
      order_by: [desc: sum(bf.file_size)],
      select: {p.id, p.name, sum(bf.file_size)}
    )
    |> Repo.all()
  end

  def stats_books_by_file_format(access) do
    from(bf in BookFile,
      join: b in ^Access.books(access),
      on: bf.book_id == b.id,
      where: is_nil(bf.deleted_at) and is_nil(b.deleted_at),
      group_by: bf.format,
      order_by: [desc: count(bf.book_id)],
      select: {bf.format, count(bf.book_id)}
    )
    |> Repo.all()
  end

  def stats_books_by_language(access) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at) and not is_nil(b.language),
      group_by: fragment("lower(?)", b.language),
      order_by: [desc: count(b.id)],
      select: {fragment("lower(?)", b.language), count(b.id)}
    )
    |> Repo.all()
  end

  def stats_books_by_age_rating(access) do
    from(b in Access.books(access),
      where: is_nil(b.deleted_at) and not is_nil(b.age_rating),
      group_by: b.age_rating,
      order_by: [desc: count(b.id)],
      select: {b.age_rating, count(b.id)}
    )
    |> Repo.all()
  end

  def stats_top_genres(access, limit \\ 20) do
    from(g in Stashix.Library.BookGenre,
      join: b in ^Access.books(access),
      on: g.book_id == b.id and is_nil(b.deleted_at),
      group_by: g.name,
      order_by: [desc: count(g.id)],
      limit: ^limit,
      select: {g.name, count(g.id)}
    )
    |> Repo.all()
  end

  def stats_top_creators(access, limit \\ 20) do
    from(c in Stashix.Library.Creator,
      join: bc in Stashix.Library.BookCredit,
      on: bc.creator_id == c.id,
      join: b in ^Access.books(access),
      on: bc.book_id == b.id and is_nil(b.deleted_at),
      group_by: c.name,
      order_by: [desc: count(bc.id)],
      limit: ^limit,
      select: {c.name, count(bc.id)}
    )
    |> Repo.all()
  end

  def stats_credits_by_role(access) do
    from(bc in Stashix.Library.BookCredit,
      join: b in ^Access.books(access),
      on: bc.book_id == b.id and is_nil(b.deleted_at),
      group_by: bc.role,
      order_by: [desc: count(bc.id)],
      select: {bc.role, count(bc.id)}
    )
    |> Repo.all()
  end

  def stats_top_characters(access, limit \\ 20) do
    from(ch in Stashix.Library.BookCharacter,
      join: b in ^Access.books(access),
      on: ch.book_id == b.id and is_nil(b.deleted_at),
      group_by: ch.name,
      order_by: [desc: count(ch.id)],
      limit: ^limit,
      select: {ch.name, count(ch.id)}
    )
    |> Repo.all()
  end

  def stats_top_publishers_by_count(access, limit \\ 20) do
    from(p in Publisher,
      join: bp in "book_publishers",
      on: bp.publisher_id == p.id,
      join: b in ^Access.books(access),
      on: bp.book_id == b.id and is_nil(b.deleted_at),
      where: is_nil(p.canonical_publisher_id) and p.hidden == false,
      group_by: [p.id, p.name],
      order_by: [desc: count(b.id)],
      limit: ^limit,
      select: {p.id, p.name, count(b.id)}
    )
    |> Repo.all()
  end

  def stats_total_pages(access) do
    from(bf in BookFile,
      join: b in ^Access.books(access),
      on: bf.book_id == b.id and is_nil(b.deleted_at),
      where: is_nil(bf.deleted_at),
      select: sum(bf.page_count)
    )
    |> Repo.one()
  end

  def stats_total_file_size(access) do
    from(bf in BookFile,
      join: b in ^Access.books(access),
      on: bf.book_id == b.id and is_nil(b.deleted_at),
      where: is_nil(bf.deleted_at),
      select: sum(bf.file_size)
    )
    |> Repo.one()
  end

  def stats_metadata_coverage(access) do
    total =
      from(b in Access.books(access), where: is_nil(b.deleted_at), select: count(b.id))
      |> Repo.one()

    with_summary =
      from(b in Access.books(access),
        where: is_nil(b.deleted_at) and not is_nil(b.summary) and b.summary != "",
        select: count(b.id)
      )
      |> Repo.one()

    with_genres =
      from(b in Access.books(access),
        join: g in Stashix.Library.BookGenre,
        on: g.book_id == b.id,
        where: is_nil(b.deleted_at),
        select: count(b.id, :distinct)
      )
      |> Repo.one()

    with_credits =
      from(b in Access.books(access),
        join: bc in Stashix.Library.BookCredit,
        on: bc.book_id == b.id,
        where: is_nil(b.deleted_at),
        select: count(b.id, :distinct)
      )
      |> Repo.one()

    with_external_ids =
      from(b in Access.books(access),
        join: ei in Stashix.Library.BookExternalId,
        on: ei.book_id == b.id,
        where: is_nil(b.deleted_at),
        select: count(b.id, :distinct)
      )
      |> Repo.one()

    %{
      total: total,
      with_summary: with_summary,
      with_genres: with_genres,
      with_credits: with_credits,
      with_external_ids: with_external_ids
    }
  end
end
