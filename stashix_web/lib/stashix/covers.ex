# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Covers do
  @moduledoc """
  Finds and stores the cover images of books and series folders.

  A cover image is a *base* file named like what it covers (`Saga 001.jpg`
  next to `Saga 001.cbz`) or a numbered *variant* of it: the base stem, a
  separator and a number (`Saga 001-1.jpg`, `Saga 001_2.png`,
  `Saga 001 (3).webp`, `Saga 001.4.jpg`). Extensions are matched without
  regard to case. A plain space is not a separator: book names already end in
  numbers. When an image's stem is exactly another book's stem in the same
  folder, it belongs to that book. The rules for admins:
  https://stashix.net/docs/admin-guide/scanner/covers/
  """

  import Ecto.Query

  require Logger

  alias Stashix.Library.{BookCover, SeriesCover}
  alias Stashix.Media.{Formats, ImageResizer, Thumbnail}
  alias Stashix.Repo

  @image_exts ~w(.jpg .jpeg .png .webp .avif .gif)
  # Series folder cover names, best first (S4, S10).
  @series_stems ~w(cover folder poster)

  @typedoc "A cover image found on disk."
  @type found :: %{
          path: Path.t(),
          source: :sidecar | :calibre | :folder,
          variant: non_neg_integer(),
          mtime: DateTime.t(),
          size: non_neg_integer()
        }

  @doc "Image extensions read as covers (lower case)."
  def image_extensions, do: @image_exts

  @doc "Whether `path` is named like a cover image."
  def image?(path), do: String.downcase(Path.extname(path)) in @image_exts

  @doc """
  The cover images next to the book at `file_path`: its base sidecar and
  numbered variants, then Calibre's `cover.jpg` when the folder is a Calibre
  book folder. Sorted base first, then by variant number, ties by file name.
  One listing of the folder; files that vanish mid-way are skipped.
  """
  @spec find_book_sidecars(Path.t()) :: [found()]
  def find_book_sidecars(file_path) do
    dir = Path.dirname(file_path)
    stem = Formats.stem(file_path)

    case File.ls(dir) do
      {:ok, names} ->
        book_stems = for n <- names, Formats.supported?(n), into: MapSet.new(), do: Formats.stem(n)

        sidecars =
          for name <- names,
              image?(name),
              variant = variant_of(Path.rootname(name), stem, book_stems),
              found = stat(Path.join(dir, name), :sidecar, variant),
              do: found

        sidecars
        |> Enum.sort_by(&{&1.variant, Path.basename(&1.path)})
        |> Kernel.++(List.wrap(calibre_cover(dir, names)))

      {:error, _} ->
        []
    end
  end

  @doc """
  The variant number of an image whose stem is `image_stem` as a cover of
  `stem`: 0 for the base file, N for a numbered variant, nil when it is not
  one. `other_stems` are the stems of the books in the folder: an image named
  exactly like one of them is that book's, not a variant of `stem`.
  """
  @spec variant_of(String.t(), String.t(), MapSet.t() | [String.t()]) :: non_neg_integer() | nil
  def variant_of(image_stem, stem, other_stems \\ [])

  def variant_of(stem, stem, _other_stems), do: 0

  def variant_of(image_stem, stem, other_stems) do
    with true <- String.starts_with?(image_stem, stem),
         false <- image_stem in other_stems,
         rest = binary_part(image_stem, byte_size(stem), byte_size(image_stem) - byte_size(stem)),
         [_ | groups] <- Regex.run(~r/^(?:[-_.](\d+)| \((\d+)\))$/, rest) do
      groups |> Enum.find(&(&1 != "")) |> String.to_integer()
    else
      _ -> nil
    end
  end

  @doc """
  The cover images of a series folder: `cover.*`, `folder.*` and `poster.*`
  (Kodi and Plex names) and their numbered variants, names matched without
  regard to case. Nothing for a Calibre book folder (it has a
  `metadata.opf`): its `cover.jpg` is the book's. Sorted like
  `find_book_sidecars/1`.
  """
  @spec find_series_covers(Path.t()) :: [found()]
  def find_series_covers(dir) do
    case File.ls(dir) do
      {:ok, names} ->
        if "metadata.opf" in names do
          []
        else
          for name <- names,
              image?(name),
              variant = series_variant(name),
              found = stat(Path.join(dir, name), :folder, variant) do
            found
          end
          |> Enum.sort_by(&{&1.variant, Path.basename(&1.path)})
        end

      {:error, _} ->
        []
    end
  end

  @doc "Whether `name` (a file name) is a series folder cover: `cover.jpg`, `Folder-2.png`, …"
  def series_cover_name?(name), do: image?(name) and series_variant(name) != nil

  defp series_variant(name) do
    stem = name |> Path.rootname() |> String.downcase()
    Enum.find_value(@series_stems, &variant_of(stem, &1))
  end

  # A Calibre book folder (it has a metadata.opf) keeps its cover as cover.jpg.
  defp calibre_cover(dir, names) do
    if "metadata.opf" in names and "cover.jpg" in names,
      do: stat(Path.join(dir, "cover.jpg"), :calibre, 0)
  end

  @doc "A found-cover map for the image at `path`, or nil when it is not a regular file."
  @spec stat(Path.t(), :sidecar | :calibre | :folder, non_neg_integer()) :: found() | nil
  def stat(path, source, variant) do
    case File.stat(path, time: :posix) do
      {:ok, %File.Stat{type: :regular, mtime: mtime, size: size}} ->
        %{path: path, source: source, variant: variant, mtime: DateTime.from_unix!(mtime), size: size}

      _ ->
        nil
    end
  end

  # ── Storing ──────────────────────────────────────────────────────────────

  @doc """
  Brings the book's cover rows in line with what is on disk, then picks the
  main cover:

    * one row per sidecar image (and `calibre_image`, Calibre's cover of a
      synced book), whose blurhash is only worked out when the file is new or
      its stamp (mtime, size) changed;
    * rows whose file is gone are deleted;
    * the embedded cover (the file's first page, or the picture a Kindle or
      FictionBook book carries) is kept in `:thumbnail_dir` and only
      extracted again when the book file's stamp changed.

  Broadcasts `{:cover_updated, book_id}` on the library's scan topic when
  anything changed. Returns the main cover, or nil when the book has none.
  """
  @spec sync_book_covers(map(), Path.t(), Path.t() | nil) :: BookCover.t() | nil
  def sync_book_covers(book, file_path, calibre_image \\ nil) do
    existing = Repo.all(from c in BookCover, where: c.book_id == ^book.id)
    {embedded, stored} = Enum.split_with(existing, &(&1.source == :embedded))

    found = with_calibre_image(find_book_sidecars(file_path), calibre_image)
    {files_changed?, rows} = sync_rows(BookCover, :book_id, book.id, stored, found)
    {embedded_changed?, embedded} = sync_embedded(book, file_path, List.first(embedded))
    {main_changed?, main} = set_main(BookCover, :book_id, book.id, rows ++ List.wrap(embedded))

    if files_changed? or embedded_changed? or main_changed?, do: broadcast_book(book.id, book.library_id)

    main
  end

  @doc """
  Brings the series' folder-cover rows in line with `series.path` (see
  `find_series_covers/1`) and picks the main one, like `sync_book_covers/3`.
  Broadcasts `{:series_cover_updated, series_id}` on
  `series_cover_topic/1` (not the scan topic: every page listens there) when
  anything changed. Returns the main cover, or nil.
  """
  @spec sync_series_covers(map()) :: SeriesCover.t() | nil
  def sync_series_covers(series) do
    stored = Repo.all(from c in SeriesCover, where: c.series_id == ^series.id)
    found = if series.path, do: find_series_covers(series.path), else: []
    {files_changed?, rows} = sync_rows(SeriesCover, :series_id, series.id, stored, found)
    {main_changed?, main} = set_main(SeriesCover, :series_id, series.id, rows)

    if files_changed? or main_changed?, do: broadcast_series(series.id)

    main
  end

  @doc "Syncs the folder covers of every live series of the library that has a folder."
  def sync_library_series_covers(library_id) do
    from(s in Stashix.Library.Series,
      where: s.library_id == ^library_id and is_nil(s.deleted_at) and not is_nil(s.path)
    )
    |> Repo.all()
    |> Task.async_stream(&sync_series_covers/1, max_concurrency: 4, ordered: false, timeout: 60_000)
    |> Stream.run()
  end

  @doc "PubSub topic of a series' cover changes."
  def series_cover_topic(series_id), do: "series_cover:#{series_id}"

  defp broadcast_book(book_id, library_id),
    do: Phoenix.PubSub.broadcast(Stashix.PubSub, "scan:#{library_id}", {:cover_updated, book_id})

  defp broadcast_series(series_id),
    do: Phoenix.PubSub.broadcast(Stashix.PubSub, series_cover_topic(series_id), {:series_cover_updated, series_id})

  @doc """
  Makes `cover` the main cover of its book or series for good (S1): it
  stays main through rescans for as long as its file is there. Any other
  pin of the same owner goes. Broadcasts like a sync. Returns the main cover.
  """
  @spec pin(BookCover.t() | SeriesCover.t()) :: BookCover.t() | SeriesCover.t()
  def pin(cover), do: repin(cover, cover.id)

  @doc "Drops the pin of `cover`'s book or series: the main cover goes back to the rule."
  @spec unpin(BookCover.t() | SeriesCover.t()) :: BookCover.t() | SeriesCover.t() | nil
  def unpin(cover), do: repin(cover, nil)

  defp repin(cover, pinned_id) do
    {schema, key, owner_id} = owner(cover)
    of_owner = from(c in schema, where: field(c, ^key) == ^owner_id)

    {:ok, main} =
      Repo.transaction(fn ->
        Repo.update_all(where(of_owner, [c], c.pinned), set: [pinned: false])
        if pinned_id, do: Repo.update_all(where(of_owner, [c], c.id == ^pinned_id), set: [pinned: true])
        {_, main} = set_main(schema, key, owner_id, Repo.all(of_owner))
        main
      end)

    case cover do
      %BookCover{book_id: id} ->
        broadcast_book(id, Repo.one(from b in Stashix.Library.Book, where: b.id == ^id, select: b.library_id))

      %SeriesCover{series_id: id} ->
        broadcast_series(id)
    end

    main
  end

  defp owner(%BookCover{book_id: id}), do: {BookCover, :book_id, id}
  defp owner(%SeriesCover{series_id: id}), do: {SeriesCover, :series_id, id}

  # Deletes rows whose file is gone and upserts one per found file.
  # {changed?, rows now stored}.
  defp sync_rows(schema, owner_key, owner_id, stored, found) do
    found_paths = MapSet.new(found, & &1.path)
    gone = Enum.reject(stored, &(&1.path in found_paths))
    Enum.each(gone, &ImageResizer.bust_cache(&1.path, {&1.mtime, &1.size}))
    Repo.delete_all(from c in schema, where: c.id in ^Enum.map(gone, & &1.id))

    by_path = Map.new(stored, &{&1.path, &1})
    upserted = Enum.map(found, &upsert_found(schema, %{owner_key => owner_id}, &1, by_path[&1.path]))
    rows = for {_, row} <- upserted, do: row

    {gone != [] or Enum.any?(upserted, &match?({:changed, _}, &1)), rows}
  end

  defp with_calibre_image(found, nil), do: found

  defp with_calibre_image(found, image) do
    if Enum.any?(found, &(&1.path == image)),
      do: found,
      else: found ++ List.wrap(stat(image, :calibre, 0))
  end

  # {:same | :changed, row}, or :failed when the row can't be written.
  defp upsert_found(schema, owner, found, nil) do
    attrs = found |> Map.merge(owner) |> Map.put(:blurhash, blurhash(found.path))

    case schema |> struct() |> schema.changeset(attrs) |> Repo.insert() do
      {:ok, row} -> {:changed, row}
      {:error, cs} -> log_failed(found.path, cs)
    end
  end

  defp upsert_found(schema, _owner, found, row) do
    restamped? = {row.mtime, row.size} != {found.mtime, found.size}
    attrs = Map.take(found, [:source, :variant, :mtime, :size])

    attrs =
      if restamped? or is_nil(row.blurhash) do
        ImageResizer.bust_cache(row.path, {row.mtime, row.size})
        Map.put(attrs, :blurhash, blurhash(found.path))
      else
        attrs
      end

    case schema.changeset(row, attrs) do
      %{changes: changes} when changes == %{} ->
        {:same, row}

      cs ->
        case Repo.update(cs) do
          {:ok, row} -> {:changed, row}
          {:error, cs} -> log_failed(found.path, cs)
        end
    end
  end

  defp log_failed(path, changeset) do
    Logger.warning("Cover #{path} not saved: #{inspect(changeset.errors)}")
    :failed
  end

  # The embedded row carries the book file's stamp, so an unchanged book is
  # not opened again. {changed?, row or nil}.
  defp sync_embedded(book, file_path, row) do
    stamp = file_stamp(file_path)

    if row && stamp && {row.mtime, row.size} == stamp && File.regular?(row.path) do
      {false, row}
    else
      extract_embedded(book, file_path, row, stamp)
    end
  end

  defp extract_embedded(book, file_path, row, stamp) do
    thumb_dir = Application.get_env(:stashix, :thumbnail_dir, "/tmp/stashix/thumbnails")
    File.mkdir_p!(thumb_dir)
    dest = Path.join(thumb_dir, "#{book.id}.jpg")
    # Keyed on the old file's stamp, so bust before overwriting it.
    ImageResizer.bust_cache(dest)

    case Thumbnail.generate(file_path, dest) do
      {:ok, _} ->
        {mtime, size} = stamp || {nil, nil}
        attrs = %{book_id: book.id, path: dest, source: :embedded, variant: 0, mtime: mtime, size: size}
        attrs = Map.put(attrs, :blurhash, blurhash(dest))

        saved =
          if row,
            do: row |> BookCover.changeset(attrs) |> Repo.update(),
            else: %BookCover{} |> BookCover.changeset(attrs) |> Repo.insert()

        case saved do
          {:ok, row} ->
            {true, row}

          {:error, cs} ->
            log_failed(dest, cs)
            {false, row}
        end

      {:error, reason} ->
        Logger.warning("Thumbnail failed for #{file_path}: #{inspect(reason)}")
        {false, row}
    end
  end

  defp file_stamp(path) do
    case stat(path, :sidecar, 0) do
      %{mtime: mtime, size: size} -> {mtime, size}
      nil -> nil
    end
  end

  @doc """
  The cover that should be main: the pinned one, else a base file, else the
  lowest variant, else (books) the embedded cover. A book's base sidecar
  beats Calibre's cover; a series' `cover.*` beats `folder.*` beats
  `poster.*`. Ties go by file name.
  """
  @spec pick_main([BookCover.t() | SeriesCover.t()]) :: BookCover.t() | SeriesCover.t() | nil
  def pick_main([]), do: nil
  def pick_main(covers), do: Enum.min_by(covers, &main_rank/1)

  @doc """
  Covers in the order they are shown and listed: main first, then the rest
  as `pick_main/1` ranks them (embedded last).
  """
  @spec in_order([BookCover.t() | SeriesCover.t()]) :: [BookCover.t() | SeriesCover.t()]
  def in_order(covers), do: Enum.sort_by(covers, &{not &1.main, main_rank(%{&1 | pinned: false})})

  @doc """
  A short tag of the cover file and its stamp (mtime, size), for a `?v=` on its
  URL so a browser can't keep a replaced image (S7). Without a stamp (rows
  from before covers were stamped, or a series card that only has the
  blurhash of the image it shows) the blurhash stands in: it is worked out
  from the image, so it changes with it. nil when there is neither.
  """
  @spec version(map() | nil) :: String.t() | nil
  def version(%{mtime: %DateTime{} = mtime, size: size} = cover),
    do: tag({Map.get(cover, :path), DateTime.to_unix(mtime), size})

  def version(%{blurhash: blurhash}) when is_binary(blurhash), do: tag(blurhash)
  def version(_), do: nil

  defp tag(term), do: term |> :erlang.phash2() |> Integer.to_string(36)

  defp main_rank(%{pinned: true}), do: {0, 0, 0, ""}
  # Ties broken by variant and file name, so main doesn't hang on row order.
  defp main_rank(%{source: :embedded} = c), do: {3, 0, c.variant, Path.basename(c.path)}
  defp main_rank(%{variant: 0} = c), do: {1, 0, kind_rank(c), Path.basename(c.path)}
  defp main_rank(c), do: {2, kind_rank(c), c.variant, Path.basename(c.path)}

  defp kind_rank(%{source: :sidecar}), do: 0
  defp kind_rank(%{source: :calibre}), do: 1

  defp kind_rank(%{source: :folder, path: path}) do
    name = path |> Path.basename() |> String.downcase()
    Enum.find_index(@series_stems, &String.starts_with?(name, &1)) || length(@series_stems)
  end

  # {changed?, main}. Clears the old main first: one main per owner is an index.
  defp set_main(schema, owner_key, owner_id, covers) do
    case pick_main(covers) do
      nil ->
        {false, nil}

      %{main: true} = main ->
        {false, main}

      main ->
        Repo.transaction(fn ->
          Repo.update_all(from(c in schema, where: field(c, ^owner_key) == ^owner_id and c.main), set: [main: false])
          Repo.update_all(from(c in schema, where: c.id == ^main.id), set: [main: true])
        end)

        {true, %{main | main: true}}
    end
  end

  @doc "Blurhash of the image at `path`, or nil when it can't be read."
  # Read from bytes: libvips caches opens by file name, so a replaced image
  # opened by path would give the old one's hash.
  def blurhash(path) do
    with {:ok, data} <- File.read(path),
         {:ok, img} <- Image.from_binary(data),
         {:ok, small} <- Image.thumbnail(img, 64),
         {:ok, flat} <- Image.flatten(small),
         {:ok, hash} <- Image.Blurhash.encode(flat, x_components: 4, y_components: 3) do
      hash
    else
      _ -> nil
    end
  end
end
