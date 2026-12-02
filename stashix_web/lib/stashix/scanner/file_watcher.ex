# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Scanner.FileWatcher do
  use GenServer
  import Ecto.Query
  require Logger

  alias Stashix.Library

  @debounce_ms 5_000
  # Calibre libraries sync as a whole once changes stop for this long, so an
  # rsync push (database and files, in any order) lands before the sync.
  @calibre_debounce_ms 30_000
  @sidecar_exts ~w(.xml .opf) ++ Stashix.Covers.image_extensions()
  # Events for paths Stashix itself just wrote (metadata write-back) are ignored
  # for this long, so our own writes don't trigger a re-import.
  @suppress_ms 30_000

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Ignore file events for `path` for a short while (we are about to write it)."
  def suppress(path) do
    GenServer.cast(__MODULE__, {:suppress, path, System.monotonic_time(:millisecond) + @suppress_ms})
  end

  @doc """
  Whether new and changed files are picked up live: `:watching`, `:idle` (no
  library folders to watch) or `{:disabled, reason}`.
  """
  def status do
    GenServer.call(__MODULE__, :status)
  catch
    :exit, _ -> {:disabled, "The file watcher process is not running."}
  end

  @impl true
  def init(_opts) do
    libraries = load_libraries()
    paths = Enum.map(libraries, & &1.root_path) |> Enum.filter(&File.dir?/1)

    {watcher_pid, status} = if paths != [], do: start_watcher(paths), else: {nil, :idle}

    {:ok,
     %{
       watcher: watcher_pid,
       status: status,
       debounce: %{},
       suppressed: %{},
       libraries: library_path_map(libraries)
     }}
  end

  @impl true
  def handle_call(:status, _from, state), do: {:reply, state.status, state}

  @impl true
  def handle_cast({:suppress, path, until}, state) do
    now = System.monotonic_time(:millisecond)
    suppressed = state.suppressed |> Map.reject(fn {_, t} -> t < now end) |> Map.put(path, until)
    {:noreply, %{state | suppressed: suppressed}}
  end

  @impl true
  def handle_info({:file_event, _pid, {path, events}}, state) do
    case calibre_library(path, state.libraries) do
      nil -> folder_event(path, events, state)
      library_id -> calibre_event(library_id, path, events, state)
    end
  end

  def handle_info({:file_event, _pid, :stop}, state) do
    {:noreply, state}
  end

  @impl true
  def handle_info({:trigger_scan_file, path, library_id}, state) do
    Logger.info("FileWatcher triggering scan for #{path}")
    Stashix.Scanner.scan_file(library_id, path)
    {:noreply, %{state | debounce: Map.delete(state.debounce, path)}}
  end

  def handle_info({:trigger_series_covers, series_id}, state) do
    Task.Supervisor.start_child(Stashix.Scanner.TaskSupervisor, fn ->
      with %{} = series <- Library.get_series(series_id), do: Stashix.Covers.sync_series_covers(series)
    end)

    {:noreply, %{state | debounce: Map.delete(state.debounce, {:series_covers, series_id})}}
  end

  def handle_info({:trigger_calibre_sync, library_id}, state) do
    Logger.info("FileWatcher: Calibre library #{library_id} changed, syncing")
    Stashix.Scanner.scan_library(library_id)
    {:noreply, %{state | debounce: Map.delete(state.debounce, {:calibre, library_id})}}
  end

  # metadata.db replaced or written, or a book file arrived: (re)start the
  # library's quiet-period timer. Journal and temp files are ignored.
  defp calibre_event(library_id, path, events, state) do
    if interesting_event?(path, events) and (Path.basename(path) == "metadata.db" or supported_file?(path)) do
      key = {:calibre, library_id}
      {existing_timer, _} = Map.get(state.debounce, key, {nil, nil})
      cancel_timer(existing_timer)
      delay = Application.get_env(:stashix, :calibre_debounce_ms, @calibre_debounce_ms)
      timer = Process.send_after(self(), {:trigger_calibre_sync, library_id}, delay)
      {:noreply, put_in(state, [:debounce, key], {timer, library_id})}
    else
      {:noreply, state}
    end
  end

  defp folder_event(path, events, state) do
    series_id = if interesting_event?(path, events), do: series_for_cover(path)

    cond do
      series_id && not suppressed?(state, path) ->
        key = {:series_covers, series_id}
        {existing_timer, _} = Map.get(state.debounce, key, {nil, nil})
        cancel_timer(existing_timer)
        timer = Process.send_after(self(), {:trigger_series_covers, series_id}, @debounce_ms)
        {:noreply, put_in(state, [:debounce, key], {timer, series_id})}

      series_id ->
        {:noreply, state}

      true ->
        book_event(path, events, state)
    end
  end

  defp book_event(path, events, state) do
    scan_path = if interesting_event?(path, events), do: book_for_file(path)

    if scan_path && not suppressed?(state, path) do
      library_id = find_library_id(scan_path, state.libraries)

      if library_id do
        {existing_timer, _} = Map.get(state.debounce, scan_path, {nil, nil})
        cancel_timer(existing_timer)
        timer = Process.send_after(self(), {:trigger_scan_file, scan_path, library_id}, @debounce_ms)
        {:noreply, put_in(state, [:debounce, scan_path], {timer, library_id})}
      else
        {:noreply, state}
      end
    else
      {:noreply, state}
    end
  end

  # FileSystem returns :ignore when its backend (inotify-tools on Linux) is
  # missing. Run without live watching rather than taking the app down;
  # a manual library scan still picks up changes.
  defp start_watcher(paths) do
    case FileSystem.start_link(dirs: paths) do
      {:ok, pid} ->
        FileSystem.subscribe(pid)
        {pid, :watching}

      other ->
        Logger.warning("FileWatcher: live watching disabled, file system watcher did not start: #{inspect(other)}")
        {nil, {:disabled, disabled_reason()}}
    end
  end

  defp disabled_reason do
    case :os.type() do
      {:unix, :linux} -> "The file system watcher could not start. It needs inotify-tools, which isn't installed."
      _ -> "The file system watcher could not start on this system. The server log has the details."
    end
  end

  defp load_libraries do
    try do
      Library.list_libraries(%{role: :admin})
    rescue
      _ -> []
    end
  end

  defp library_path_map(libraries) do
    Map.new(libraries, fn lib -> {lib.root_path, {lib.id, lib.source}} end)
  end

  defp suppressed?(state, path) do
    case Map.get(state.suppressed, path) do
      nil -> false
      until -> System.monotonic_time(:millisecond) < until
    end
  end

  defp supported_file?(path), do: Stashix.Media.Formats.supported?(path)

  defp sidecar_file?(path) do
    String.downcase(Path.extname(path)) in @sidecar_exts
  end

  @doc """
  The book file to rescan when `path` changes: the book itself, the book a
  sidecar (metadata or cover image, base or numbered variant) belongs to, or
  nil.
  """
  def book_for_file(path) do
    cond do
      supported_file?(path) -> path
      Stashix.Covers.image?(path) -> find_book_for_cover(path)
      sidecar_file?(path) -> find_comic_for_sidecar(path)
      true -> nil
    end
  end

  @doc """
  The id of the series whose folder cover `path` is (`cover.*`, `folder.*`,
  `poster.*` or a variant, in a known series folder), or nil. A Calibre book
  folder's `cover.jpg` (next to a `metadata.opf`) is the book's, not this.
  """
  def series_for_cover(path) do
    dir = Path.dirname(path)

    if Stashix.Covers.series_cover_name?(Path.basename(path)) and not File.exists?(Path.join(dir, "metadata.opf")) do
      from(s in Stashix.Library.Series, where: s.path == ^dir and is_nil(s.deleted_at), select: s.id, limit: 1)
      |> Stashix.Repo.one()
    end
  end

  @doc """
  Whether the events on `path` may change a book. A cover image counts when
  it goes away too: the book falls back to another cover.
  """
  def interesting_event?(path, events) do
    wanted =
      if Stashix.Covers.image?(path),
        do: [:created, :modified, :moved_to, :deleted, :moved_from],
        else: [:created, :modified, :moved_to]

    Enum.any?(events, &(&1 in wanted))
  end

  # Calibre's `metadata.opf` belongs to the book files of its folder (one
  # book, maybe several formats); scanning one updates the book.
  defp find_comic_for_sidecar(sidecar_path) do
    if Path.basename(sidecar_path) == "metadata.opf",
      do: sidecar_path |> Path.dirname() |> first_book_file(),
      else: find_comic_for_stem(sidecar_path)
  end

  # The book whose cover (base or variant) the image is; an exact stem wins.
  # Calibre's cover.jpg goes to the folder's book when there is a metadata.opf.
  defp find_book_for_cover(image_path) do
    dir = Path.dirname(image_path)
    image_stem = Path.rootname(Path.basename(image_path))

    with {:ok, names} <- File.ls(dir) do
      books = names |> Enum.filter(&supported_file?/1) |> Enum.sort()
      stems = MapSet.new(books, &Stashix.Media.Formats.stem/1)

      cond do
        found = Enum.find(books, &(Stashix.Media.Formats.stem(&1) == image_stem)) ->
          Path.join(dir, found)

        image_stem == "cover" and "metadata.opf" in names ->
          first_book_file(dir)

        found = Enum.find(books, &Stashix.Covers.variant_of(image_stem, Stashix.Media.Formats.stem(&1), stems)) ->
          Path.join(dir, found)

        true ->
          nil
      end
    else
      _ -> nil
    end
  end

  defp first_book_file(dir) do
    case File.ls(dir) do
      {:ok, names} -> names |> Enum.sort() |> Enum.find(&supported_file?/1) |> then(&(&1 && Path.join(dir, &1)))
      _ -> nil
    end
  end

  defp find_comic_for_stem(sidecar_path) do
    base = Stashix.Metadata.Sidecar.stem(sidecar_path)

    Enum.find_value(Stashix.Media.Formats.extensions(), fn ext ->
      candidate = base <> ext
      if File.exists?(candidate), do: candidate
    end)
  end

  defp find_library_id(path, libraries) do
    Enum.find_value(libraries, fn {root, {id, _source}} ->
      if inside?(path, root), do: id
    end)
  end

  defp calibre_library(path, libraries) do
    Enum.find_value(libraries, fn {root, {id, source}} ->
      if source == :calibre and inside?(path, root), do: id
    end)
  end

  defp inside?(path, root), do: path == root or String.starts_with?(path, String.trim_trailing(root, "/") <> "/")

  defp cancel_timer(nil), do: :ok
  defp cancel_timer(ref), do: Process.cancel_timer(ref)
end
