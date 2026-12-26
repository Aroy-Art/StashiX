# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.BookLive do
  use StashixWeb, :live_view

  alias Stashix.{Formatters, Library, Metadata, Repo, Scanner, Slug}
  alias StashixWeb.Live.{CanonicalUrl, ReaderAnnotations}
  alias Stashix.Accounts.User
  alias Stashix.Metadata.Roles
  import StashixWeb.MetadataComponents
  import StashixWeb.DetailComponents
  import StashixWeb.DialogHistory

  on_mount {StashixWeb.Live.Hooks, :require_auth}

  @admin_events ~w(fetch_metadata toggle_metadata_lock rescan_book pin_cover unpin_cover)

  @impl true
  def mount(%{"id" => param}, _session, socket) do
    id = Slug.resolve!(Stashix.Library.Book, param)
    book = Library.get_book_with_series(socket.assigns.access, id)
    library = Library.get_readable_library!(socket.assigns.access, book.library_id)

    progress = Library.get_progress(socket.assigns.current_user.id, id)
    current_page = (progress && progress.current_page) || 0
    progression = (progress && progress.progression) || 0.0
    {prev_book, next_book} = Library.get_adjacent_books(socket.assigns.access, book)
    volume_counts = Library.series_volume_counts(socket.assigns.access, book)
    selected_file = Library.get_preferred_book_file(book)

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Stashix.PubSub, "scan:#{library.id}")
      Metadata.subscribe(library.id)
    end

    socket = CanonicalUrl.attach(socket, :book)

    {:ok,
     socket
     |> track_dialogs(~w(edit identify))
     |> assign(
       page_title: book.title,
       book: book,
       library: library,
       progress: current_page,
       progression: progression,
       fully_read: progression >= 1,
       prev_book: prev_book,
       next_book: next_book,
       volume_counts: volume_counts,
       selected_file: selected_file,
       can_download: Stashix.Library.Access.can_download?(socket.assigns.access, book.library_id),
       can_share: Stashix.Shares.can_share?(socket.assigns.current_user, socket.assigns.access, book),
       scanning: false,
       show_admin_menu: false,
       sources_ready: socket.assigns.current_user.role == :admin && Stashix.Metadata.Sources.any_ready?(),
       # Calibre keeps this book's metadata: no matching, rescans sync the library.
       calibre: Stashix.Calibre.library?(library),
       show_edit_dialog: false,
       show_identify_dialog: false,
       external_ids: load_external_ids(book),
       annotations: Stashix.Annotations.list(socket.assigns.current_user.id, book.id),
       book_details: Library.get_book_details(socket.assigns.access, book.id),
       all_publishers: Library.list_all_publishers(),
       in_collections: Stashix.Collections.holding_book(socket.assigns.current_user, socket.assigns.access, book.id),
       covers: load_covers(socket.assigns.access, book)
     )}
  end

  defp load_covers(access, book),
    do: access |> Library.list_book_covers(book.id) |> cover_slides(~p"/api/books/#{book.id}/covers")

  @impl true
  def handle_params(params, uri, socket) do
    admin = socket.assigns.current_user.role == :admin

    socket =
      assign(socket,
        show_edit_dialog: params["edit"] == "true" && admin,
        show_identify_dialog: params["identify"] == "true" && admin,
        # Share links use the address the page was opened on.
        base_url: %{URI.parse(uri) | path: nil, query: nil, fragment: nil} |> URI.to_string()
      )

    {:noreply, socket}
  end

  @impl true
  # Metadata editing and rescans are admin-only; the UI hides them for other
  # users, and this drops the events if sent anyway.
  def handle_event(event, _params, %{assigns: %{current_user: %{role: role}}} = socket)
      when event in @admin_events and role != :admin do
    {:noreply, socket}
  end

  def handle_event(event, %{"id" => cover_id}, socket) when event in ~w(pin_cover unpin_cover) do
    %{access: access, book: book} = socket.assigns
    cover = Library.get_book_cover!(access, book.id, cover_id)
    if event == "pin_cover", do: Stashix.Covers.pin(cover), else: Stashix.Covers.unpin(cover)
    {:noreply, socket}
  end

  def handle_event("mark_unread", _params, socket) do
    Library.update_progress(socket.assigns.access, socket.assigns.current_user.id, socket.assigns.book.id, 0)
    {:noreply, assign(socket, progress: 0, progression: 0.0, fully_read: false)}
  end

  def handle_event("mark_read", _params, socket) do
    book = socket.assigns.book
    last = max(book.page_count - 1, 0)
    Library.update_progress(socket.assigns.access, socket.assigns.current_user.id, book.id, last, progression: 1.0)
    {:noreply, assign(socket, progress: last, progression: 1.0, fully_read: true)}
  end

  def handle_event("toggle_admin_menu", _params, socket) do
    {:noreply, assign(socket, show_admin_menu: !socket.assigns.show_admin_menu)}
  end

  def handle_event("open_edit_dialog", _params, socket) do
    {:noreply, push_patch(socket, to: ~p"/book/#{socket.assigns.book}?edit=true")}
  end

  def handle_event("close_edit_dialog", _params, socket) do
    {:noreply, close_dialog(socket, ~p"/book/#{socket.assigns.book}")}
  end

  def handle_event("select_format", %{"format" => fmt}, socket) do
    book = socket.assigns.book
    fmt_atom = String.to_existing_atom(fmt)
    file = Enum.find(book.files, &(&1.format == fmt_atom))
    {:noreply, assign(socket, selected_file: file)}
  end

  def handle_event("fetch_metadata", _params, socket) do
    case Metadata.enqueue_book(socket.assigns.book.id) do
      {:ok, _} -> {:noreply, put_flash(socket, :info, gettext("Looking up metadata in the background…"))}
      {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Could not queue metadata lookup"))}
    end
  end

  def handle_event("open_identify_dialog", _params, socket) do
    {:noreply, push_patch(socket, to: ~p"/book/#{socket.assigns.book}?identify=true")}
  end

  def handle_event("close_identify_dialog", _params, socket) do
    {:noreply, close_dialog(socket, ~p"/book/#{socket.assigns.book}")}
  end

  def handle_event("toggle_metadata_lock", _params, socket) do
    book = socket.assigns.book
    {:ok, _} = Metadata.set_locked(book, !book.metadata_locked)
    {:noreply, reload_book(socket)}
  end

  def handle_event("rescan_book", _params, socket) do
    Scanner.scan_book(socket.assigns.book.id)
    {:noreply, assign(socket, scanning: true, show_admin_menu: false)}
  end

  @impl true
  def handle_info({:collections_changed, _item}, socket) do
    %{current_user: user, access: access, book: book} = socket.assigns
    {:noreply, assign(socket, in_collections: Stashix.Collections.holding_book(user, access, book.id))}
  end

  def handle_info({:scan_progress, %{done: true}}, socket) do
    book = Library.get_book_with_series(socket.assigns.access, socket.assigns.book.id)
    progress = Library.get_progress(socket.assigns.current_user.id, book.id)
    current_page = (progress && progress.current_page) || 0
    progression = (progress && progress.progression) || 0.0
    {prev_book, next_book} = Library.get_adjacent_books(socket.assigns.access, book)
    volume_counts = Library.series_volume_counts(socket.assigns.access, book)

    current_format = socket.assigns.selected_file && socket.assigns.selected_file.format
    selected_file = Library.get_preferred_book_file(book, current_format)

    {:noreply,
     assign(socket,
       scanning: false,
       book: book,
       progress: current_page,
       progression: progression,
       fully_read: progression >= 1,
       page_title: book.title,
       prev_book: prev_book,
       next_book: next_book,
       volume_counts: volume_counts,
       selected_file: selected_file
     )}
  end

  def handle_info({:cover_updated, book_id}, socket) do
    if socket.assigns.book.id == book_id do
      book = Library.get_book_with_series(socket.assigns.access, book_id)
      {:noreply, assign(socket, book: book, covers: load_covers(socket.assigns.access, book))}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:scan_progress, _}, socket), do: {:noreply, socket}
  def handle_info({:book_added, _}, socket), do: {:noreply, socket}

  def handle_info({:metadata_updated, :book, id}, %{assigns: %{book: %{id: id}}} = socket) do
    {:noreply, reload_book(socket)}
  end

  def handle_info({:metadata_updated, _, _}, socket), do: {:noreply, socket}

  def handle_info({:book_edit_saved, _id}, socket) do
    {:noreply,
     socket
     |> reload_book()
     |> put_flash(:info, gettext("Metadata saved"))
     |> close_dialog(~p"/book/#{socket.assigns.book}")}
  end

  def handle_info({:identify_applied, :book, _id}, socket) do
    {:noreply,
     socket
     |> reload_book()
     |> put_flash(:info, gettext("Metadata applied"))
     |> close_dialog(~p"/book/#{socket.assigns.book}")}
  end

  defp reload_book(socket) do
    book = Library.get_book_with_series(socket.assigns.access, socket.assigns.book.id)
    current_format = socket.assigns.selected_file && socket.assigns.selected_file.format

    assign(socket,
      book: book,
      page_title: book.title,
      external_ids: load_external_ids(book),
      book_details: Library.get_book_details(socket.assigns.access, book.id),
      selected_file: Library.get_preferred_book_file(book, current_format)
    )
  end

  defp load_external_ids(book), do: Repo.preload(book, [:external_ids, :urls]) |> Map.take([:external_ids, :urls])

  # `{label, href}` pills: one per external ID, then any stored URL for a site not already linked.
  # A stored URL for the source's own site wins over the one built from the ID.
  defp external_links(%{external_ids: ids, urls: urls}) do
    sources =
      Enum.map(ids, fn e ->
        source = to_string(e.source)

        {host, fallback} =
          case source do
            "Comic Vine" ->
              {"comicvine.gamespot.com", "https://comicvine.gamespot.com/issue/4000-#{e.source_id}/"}

            "Grand Comics Database" ->
              {"comics.org", "https://www.comics.org/issue/#{e.source_id}/"}

            "Metron" ->
              {"metron.cloud", nil}

            "Google Books" ->
              {"books.google.com", "https://books.google.com/books?id=#{URI.encode_www_form(e.source_id)}"}

            "Amazon" ->
              {"amazon.com", "https://www.amazon.com/dp/#{URI.encode_www_form(e.source_id)}"}

            "Goodreads" ->
              {"goodreads.com", "https://www.goodreads.com/book/show/#{URI.encode_www_form(e.source_id)}"}

            "Open Library" ->
              {"openlibrary.org", "https://openlibrary.org/books/#{URI.encode_www_form(e.source_id)}"}

            "ISSN" ->
              {"portal.issn.org", "https://portal.issn.org/resource/ISSN/#{URI.encode_www_form(e.source_id)}"}

            "DOI" ->
              {"doi.org", "https://doi.org/#{URI.encode(e.source_id)}"}

            _ ->
              {nil, nil}
          end

        {source, (host && Enum.find_value(urls, &(url_host(&1.url) == host && &1.url))) || fallback}
      end)

    linked = for {_source, href} <- sources, href, do: url_host(href)

    sources ++ for(u <- urls, url_host(u.url) not in linked, do: {url_host(u.url) || u.url, u.url})
  end

  defp url_host(url) do
    case URI.parse(url).host do
      nil -> nil
      host -> String.replace_prefix(host, "www.", "")
    end
  end

  # Scalar facts for the details grid; empty values are dropped by the grid.
  defp book_facts(d) do
    [
      {gettext("Stories"), Enum.map_join(d.stories, ", ", & &1.name)},
      {gettext("Story Arcs"),
       Enum.map_join(d.story_arcs, ", ", fn a ->
         if a.arc_number, do: "#{a.name} ##{a.arc_number}", else: a.name
       end)},
      {gettext("Imprint"), d.imprint && d.imprint.name},
      {gettext("Type"), d.type not in [nil, "", "issue"] && String.capitalize(d.type)},
      {gettext("Collection"), d.collection_title},
      {gettext("Alt. number"), d.alternative_number},
      {gettext("Cover date"), d.cover_date && fact_date("book-cover-date", d.cover_date, "month")},
      {gettext("In stores"), d.store_date && fact_date("book-store-date", d.store_date, "date")},
      {gettext("Price"), Enum.map_join(d.prices, " / ", fn p -> "#{Format.decimal(p.amount)} #{p.country}" end)},
      {gettext("Rating"), rating(d.rating)},
      {gettext("Community rating"), community_rating(d)},
      {"ISBN", d.isbn},
      {"UPC", d.upc},
      {gettext("Added"), d.added_at && fact_date("book-added-at", d.added_at, "date")}
    ]
    |> Enum.concat(custom_facts(d.calibre_fields))
    |> Enum.map(fn {label, value} -> {label, value || nil} end)
  end

  defp fact_date(id, date, format) do
    assigns = %{id: id, date: date, format: format}

    ~H"""
    <.local_time id={@id} value={@date} format={@format} />
    """
  end

  # Calibre custom columns, by column name.
  defp custom_facts(fields) when is_map(fields) do
    fields
    |> Enum.sort_by(fn {_label, %{"name" => name}} -> String.downcase(name) end)
    |> Enum.map(fn {label, %{"name" => name, "type" => type, "value" => value}} ->
      {name, custom_value(label, type, value)}
    end)
  end

  defp custom_facts(_fields), do: []

  defp custom_value(_label, "bool", value), do: if(value, do: gettext("Yes"), else: gettext("No"))
  defp custom_value(_label, "rating", value), do: rating(value)
  defp custom_value(_label, "float", value), do: Format.decimal(value * 1.0)

  defp custom_value(_label, "series", %{"name" => name, "index" => index}),
    do: "#{name} ##{Format.decimal(index * 1.0)}"

  defp custom_value(label, "datetime", value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> fact_date("book-custom-#{label}", date, "date")
      _ -> value
    end
  end

  defp custom_value(_label, _type, value) when is_list(value), do: Enum.join(value, ", ")
  defp custom_value(_label, _type, value), do: to_string(value)

  # The library's 0–5 rating (from Calibre), as stars.
  defp rating(nil), do: nil

  defp rating(stars) do
    full = trunc(stars)
    half = if stars - full >= 0.5, do: "½", else: ""
    String.duplicate("★", full) <> half <> " " <> Format.decimal(stars * 1.0) <> " / 5"
  end

  defp community_rating(%{community_rating: nil}), do: nil

  defp community_rating(%{community_rating: rating, community_rating_count: count}) do
    votes = if count && count > 0, do: " · " <> ngettext("1 vote", "%{count} votes", count), else: ""
    Format.decimal(rating * 1.0) <> votes
  end

  defp book_display_title(book), do: book.title

  # A CV "volume" with exactly one issue is a standalone TPB/OGN — don't show
  # the series eyebrow (it would duplicate the title) or a meaningless "#1" prefix.
  defp standalone_volume?(%{series: %{issue_count: 1}}), do: true
  defp standalone_volume?(_), do: false

  defp relative_path(path, library) do
    library.name <>
      "/" <> (String.replace_prefix(path, library.root_path, "") |> String.trim_leading("/"))
  end

  attr :book, :map, required: true
  attr :dir, :atom, required: true, values: [:prev, :next]
  attr :volume_counts, :map, default: %{}

  defp adjacent_card(assigns) do
    ~H"""
    <.link
      navigate={~p"/book/#{slug_param(@book)}"}
      class={[
        "group flex items-center gap-4 min-w-0 p-2 rounded-md bg-fg/[0.03] hover:bg-fg/[0.08] ring-1 ring-edge hover:ring-edge-hover transition-colors",
        @dir == :next && "flex-row-reverse text-right"
      ]}
    >
      <div class="relative w-12 md:w-16 aspect-[2/3] flex-shrink-0 rounded-sm overflow-hidden bg-surface">
        <.blurhash_image
          id={"nav-#{@dir}-#{@book.id}"}
          src={~p"/api/books/#{@book.id}/cover?s=s"}
          blurhash={@book.blurhash}
          onerror="this.style.display='none'"
        />
      </div>
      <div class="min-w-0 flex-1">
        <.eyebrow size="sm" tone="muted" class={["flex items-center gap-1", @dir == :next && "justify-end"]}>
          <.icon :if={@dir == :prev} name="lucide-arrow-left" class="w-3 h-3" />
          {if @dir == :prev, do: gettext("Previous"), else: gettext("Next")}
          <.icon :if={@dir == :next} name="lucide-arrow-right" class="w-3 h-3" />
        </.eyebrow>
        <p
          :if={label = Formatters.book_number_label(@book, @volume_counts)}
          class="font-display font-black text-2xl leading-none text-fg mt-1 tabular-nums"
        >
          {label}
        </p>
        <p class="text-xs text-muted truncate group-hover:text-fg-soft transition-colors mt-1">
          {@book.title}
        </p>
        <p class="text-[10px] text-muted mt-0.5 tabular-nums">
          {[@book.year, @book.page_count > 0 && "#{@book.page_count} pp"]
          |> Enum.filter(& &1)
          |> Enum.join(" · ")}
        </p>
      </div>
    </.link>
    """
  end

  # One file downloads straight away; with several, a menu picks the format
  # (or all of them, as a ZIP).
  attr :book, :map, required: true

  defp download_button(%{book: %{files: [file]}} = assigns) do
    assigns = assign(assigns, file: file)

    ~H"""
    <.text_link tone="action" href={~p"/api/books/#{@book.id}/download?#{[formats: @file.format]}"} download>
      <.icon name="lucide-download" class="w-4 h-4" />
      {gettext("Download")}
    </.text_link>
    """
  end

  defp download_button(assigns) do
    ~H"""
    <.ink_menu id="download-menu" align="start" class="self-stretch">
      <:trigger class={[text_link_class("action"), "h-full"]}>
        <.icon name="lucide-download" class="w-4 h-4" />
        {gettext("Download")}
        <.icon name="lucide-chevron-down" class="w-3.5 h-3.5 -ml-1 max-sm:hidden" />
      </:trigger>
      <.menu_item
        :for={f <- @book.files}
        icon="lucide-file"
        href={~p"/api/books/#{@book.id}/download?#{[formats: f.format]}"}
        download
      >
        <span class="flex items-baseline justify-between gap-4">
          {String.upcase(to_string(f.format))}
          <span
            :if={f.file_size > 0}
            class="font-sans font-normal normal-case tracking-normal text-xs text-muted tabular-nums"
          >
            {Format.file_size(f.file_size)}
          </span>
        </span>
      </.menu_item>
      <.menu_separator />
      <.menu_item icon="lucide-file-archive" href={~p"/api/books/#{@book.id}/download"} download>
        {gettext("All formats (ZIP)")}
      </.menu_item>
    </.ink_menu>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <% number_label = !standalone_volume?(@book) && Formatters.book_number_label(@book, @volume_counts) %>
    <% numbered = !!number_label %>
    <%!-- The giant numeral: the issue number, unless the label leads with the volume --%>
    <% numeral =
      numbered &&
        if(String.starts_with?(number_label, "Vol."),
          do: to_string(@book.volume),
          else: Formatters.format_issue_number(@book.issue_number)
        ) %>
    <% in_progress = !@fully_read && @progression > 0 %>
    <.page cover_src={@book.cover && StashixWeb.CoverUrl.book(@book, s: "s")}>
      <.crumbs crumbs={
        [{gettext("Home"), "/"}, {@library.name, ~p"/library/#{@library}"}] ++
          if(@book.series, do: [{@book.series.name, ~p"/series/#{@book.series}"}], else: []) ++
          [{if(numbered && @book.series, do: number_label, else: @book.title), nil}]
      }>
        <:actions :if={@current_user.role == :admin}>
          <.ink_menu id="book-admin-menu">
            <:trigger class="flex items-center gap-1.5 px-3 h-8 text-xs font-medium rounded-full bg-fg/5 hover:bg-fg/15 text-fg-soft hover:text-fg backdrop-blur-sm transition-colors">
              <.icon name="lucide-settings" class="w-3.5 h-3.5" /> {gettext("Admin")}
              <.icon name="lucide-chevron-down" class="w-3 h-3" />
            </:trigger>
            <.menu_item icon="lucide-pencil" phx-click="open_edit_dialog">{gettext("Edit metadata")}</.menu_item>
            <.needs_sources :if={!@calibre} ready={@sources_ready} class="block">
              <.menu_item icon="lucide-cloud-download" phx-click="fetch_metadata" disabled={!@sources_ready}>
                {gettext("Fetch metadata")}
              </.menu_item>
              <.menu_item icon="lucide-scan-search" phx-click="open_identify_dialog" disabled={!@sources_ready}>
                {gettext("Identify…")}
              </.menu_item>
            </.needs_sources>
            <.menu_item
              :if={!@calibre}
              icon={if @book.metadata_locked, do: "lucide-lock-open", else: "lucide-lock"}
              phx-click="toggle_metadata_lock"
            >
              {if @book.metadata_locked, do: gettext("Unlock metadata"), else: gettext("Lock metadata")}
            </.menu_item>
            <.menu_separator />
            <.menu_item
              icon={if @scanning, do: "lucide-loader-circle", else: "lucide-zap"}
              icon_class={if @scanning, do: "animate-spin"}
              tone="warning"
              phx-click="rescan_book"
            >
              {cond do
                @scanning -> gettext("Scanning…")
                @calibre -> gettext("Sync with Calibre")
                true -> gettext("Force rescan")
              end}
            </.menu_item>
          </.ink_menu>
        </:actions>
      </.crumbs>

      <%!-- Hero: tilted cover, giant issue number behind the title --%>
      <header class="relative flex flex-col items-center sm:flex-row sm:items-end gap-8 sm:gap-10 pt-2">
        <.ghost_numeral
          :if={numbered}
          class="hidden sm:block absolute -top-4 right-0 text-[11rem] md:text-[15rem]"
        >
          {numeral}
        </.ghost_numeral>

        <.hero_cover
          id={"book-cover-#{@book.id}"}
          src={@book.cover && StashixWeb.CoverUrl.book(@book, s: "l")}
          full_src={@book.cover && StashixWeb.CoverUrl.book(@book, s: "xl")}
          alt={@book.title}
          blurhash={@book.cover && @book.cover.blurhash}
          covers={@covers}
        >
          <:cover_actions :let={slide} :if={@current_user.role == :admin}>
            <.cover_menu slide={slide} />
          </:cover_actions>
        </.hero_cover>

        <div class="relative min-w-0 flex-1 text-center sm:text-left sm:pb-2">
          <%!-- Issue sticker + series eyebrow --%>
          <div
            :if={numbered || (@book.series && !standalone_volume?(@book))}
            class="rise flex items-center justify-center sm:justify-start flex-wrap gap-x-3 gap-y-2 mb-3"
            style="--i:1"
          >
            <.sticker :if={numbered} size="lg">{number_label}</.sticker>
            <.eyebrow :if={@book.series && !standalone_volume?(@book)}>
              <.link navigate={~p"/series/#{@book.series}"} class="hover:text-fg transition-colors">
                {@book.series.name}
              </.link>
              <span :if={@book.series.start_year} class="text-muted tracking-normal font-normal ml-1">
                ({@book.series.start_year}{cond do
                  @book.series.end_year -> "–#{@book.series.end_year}"
                  @book.series.ongoing -> "–"
                  true -> ""
                end})
              </span>
            </.eyebrow>
          </div>

          <.display_heading level={1} size="hero" class="rise" style="--i:2">
            {book_display_title(@book)}<span :if={numbered} class="sr-only">{" " <> number_label}</span>
          </.display_heading>

          <div
            class="rise flex items-center justify-center sm:justify-start flex-wrap gap-x-3 gap-y-1 mt-4 text-sm text-fg-soft tabular-nums"
            style="--i:3"
          >
            <span :if={@book.year}>{@book.year}</span>
            <span :if={@book.page_count > 0}>{ngettext("1 page", "%{count} pages", @book.page_count)}</span>
            <span :if={@fully_read} class="inline-flex items-center gap-1 text-success">
              <.icon name="lucide-check" class="w-3.5 h-3.5" /> {gettext("Read")}
            </span>
            <span :if={in_progress && @book.page_count > 0} class="text-accent">
              {gettext("Page %{page} of %{count}", page: @progress + 1, count: @book.page_count)}
            </span>
          </div>

          <%!-- Progress bar --%>
          <.progress_bar
            :if={in_progress}
            value={@progression}
            label={gettext("Reading progress")}
            class="rise h-1.5 mt-3 mx-auto sm:mx-0 max-w-xs"
            style="--i:3"
          />

          <%!-- Format pills (only when multiple files exist) --%>
          <div
            :if={length(@book.files) > 1}
            class="rise flex items-center justify-center sm:justify-start gap-1.5 mt-5"
            style="--i:4"
          >
            <.eyebrow tag="span" size="sm" tone="muted" class="mr-1">{gettext("Format")}</.eyebrow>
            <%= for f <- @book.files do %>
              <%= if @selected_file && f.id == @selected_file.id do %>
                <span class="px-2.5 py-1 text-xs font-semibold rounded-full bg-fg text-canvas">
                  {String.upcase(to_string(f.format))}
                </span>
              <% else %>
                <button
                  phx-click="select_format"
                  phx-value-format={to_string(f.format)}
                  class="px-2.5 py-1 text-xs font-semibold rounded-full border border-edge text-fg-soft hover:border-edge-hover hover:text-fg transition-colors"
                >
                  {String.upcase(to_string(f.format))}
                </button>
              <% end %>
            <% end %>
          </div>

          <%!-- Read, download and collection buttons --%>
          <div
            class="rise relative z-10 flex items-center justify-center sm:justify-start gap-5 flex-wrap mt-7"
            style="--i:5"
          >
            <.split_button
              :if={@book.page_count > 0 && @selected_file}
              class={split_full_on_phone()}
              navigate={
                if @fully_read,
                  do: ~p"/read/#{@book}?#{[page: 0, format: @selected_file.format]}",
                  else: ~p"/read/#{@book}?#{[format: @selected_file.format]}"
              }
            >
              <.icon name="lucide-play" class="w-4 h-4" />
              {cond do
                @fully_read -> gettext("Read Again")
                @progression > 0 -> gettext("Continue")
                true -> gettext("Read")
              end}
              <:aside>
                <.ink_menu id="read-options-menu">
                  <:trigger class={split_aside_class()} label={gettext("More reading options")}>
                    <.icon name="lucide-chevron-down" class="w-4 h-4" />
                  </:trigger>
                  <.menu_item
                    :if={@progression > 0 && !@fully_read}
                    icon="lucide-rotate-ccw"
                    navigate={~p"/read/#{@book}?#{[page: 0, format: @selected_file.format]}"}
                  >
                    {gettext("Read from beginning")}
                  </.menu_item>
                  <.menu_item
                    icon="lucide-hat-glasses"
                    navigate={
                      ~p"/read/#{@book}?#{[page: if(@fully_read, do: 0), format: @selected_file.format, incognito: 1] |> Enum.reject(&is_nil(elem(&1, 1)))}"
                    }
                  >
                    {gettext("Read incognito")}
                  </.menu_item>
                  <.menu_item :if={!@fully_read} icon="lucide-circle-check-big" phx-click="mark_read">
                    {gettext("Mark as read")}
                  </.menu_item>
                  <.menu_item :if={@fully_read || @progression > 0} icon="lucide-circle-x" phx-click="mark_unread">
                    {gettext("Mark as unread")}
                  </.menu_item>
                </.ink_menu>
              </:aside>
            </.split_button>
            <.action_bar>
              <.download_button :if={@can_download} book={@book} />
              <.live_component
                module={StashixWeb.CollectionPicker}
                id="collection-picker"
                item={{:book, @book.id}}
                title={@book.title}
                current_user={@current_user}
                access={@access}
              />
              <.live_component
                :if={@can_share}
                module={StashixWeb.ShareButton}
                id="share-button"
                item={@book}
                title={@book.title}
                current_user={@current_user}
                access={@access}
                base_url={@base_url}
                utc_offset={@utc_offset}
              />
            </.action_bar>
          </div>
        </div>
      </header>

      <%!-- Summary --%>
      <section :if={@book.summary && @book.summary != ""} class="max-w-3xl">
        <.clamp_text id="book-summary" text={@book.summary} class="text-[15px] text-fg-soft leading-7" />
      </section>

      <.indicia>
        <:item label={gettext("Publisher")} show={@book.publishers != []}>
          <%= for {pub, idx} <- Enum.with_index(@book.publishers) do %>
            <span :if={idx > 0} class="text-muted"> / </span>
            <.link navigate={~p"/publisher/#{pub}"} class="hover:text-accent transition-colors">{pub.name}</.link>
          <% end %>
        </:item>
        <:item label={gettext("Format")} show={User.ui_setting(@current_user, "extended_book_info") == "on"}>
          {if @selected_file, do: String.upcase(to_string(@selected_file.format)), else: "—"}
        </:item>
        <:item
          label={gettext("Size")}
          show={
            User.ui_setting(@current_user, "extended_book_info") == "on" &&
              @selected_file != nil && @selected_file.file_size > 0
          }
        >
          {Format.file_size(@selected_file.file_size)}
        </:item>
        <:item label={gettext("Language")} show={@book.language != nil}>
          {Formatters.language_name(@book.language)}
        </:item>
        <:item label={gettext("Age Rating")}>{Formatters.format_age_rating(@book.age_rating)}</:item>
        <:item label={gettext("Collections")} show={@in_collections != []}>
          <span id="book-collections">
            <%= for {c, idx} <- Enum.with_index(@in_collections) do %>
              <span :if={idx > 0} class="text-muted"> / </span>
              <.link navigate={~p"/collection/#{c.id}"} class="hover:text-accent transition-colors">{c.name}</.link>
            <% end %>
          </span>
        </:item>
      </.indicia>

      <.details_panel
        id="book-details"
        credits={Roles.group(@book_details.credits)}
        facts={book_facts(@book_details)}
        genres={Enum.map(@book_details.genres, & &1.name)}
        tags={Enum.map(@book_details.tags, & &1.name)}
        characters={Enum.map(@book_details.characters, & &1.name)}
        teams={Enum.map(@book_details.teams, & &1.name)}
        locations={Enum.map(@book_details.locations, & &1.name)}
        universes={
          Enum.map(@book_details.universes, fn u ->
            if u.designation in [nil, ""], do: u.name, else: "#{u.name} (#{u.designation})"
          end)
        }
        reprints={Enum.map(@book_details.reprints, & &1.name)}
        links={external_links(@external_ids)}
        notes={@book.notes}
      />

      <.highlights :if={@annotations != []} book={@book} annotations={@annotations} />

      <%!-- Prev / Next navigation --%>
      <nav :if={@prev_book || @next_book} class="grid grid-cols-2 gap-3" aria-label={gettext("Adjacent issues")}>
        <.adjacent_card :if={@prev_book} book={@prev_book} dir={:prev} volume_counts={@volume_counts} />
        <div :if={!@prev_book}></div>
        <.adjacent_card :if={@next_book} book={@next_book} dir={:next} volume_counts={@volume_counts} />
      </nav>

      <%!-- Metadata source + file path --%>
      <footer class="space-y-2">
        <%= if @book.metadata_locked || @book.metadata_matched_at do %>
          <div class="flex flex-wrap items-center gap-2 text-xs text-muted">
            <%= if @book.metadata_locked do %>
              <span class="inline-flex items-center gap-1 text-warn/80" title={gettext("Excluded from automatic matching")}>
                <.icon name="lucide-lock" class="w-3 h-3" /> {gettext("Locked")}
              </span>
            <% end %>
            <%= if @book.metadata_matched_at do %>
              <span>
                {gettext("Metadata from %{source}",
                  source:
                    (Stashix.Metadata.Sources.module(@book.metadata_source || "") &&
                       Stashix.Metadata.Sources.module(@book.metadata_source).name()) || @book.metadata_source
                )} · <.local_time id="book-metadata-matched" value={@book.metadata_matched_at} />
              </span>
            <% end %>
          </div>
        <% end %>
        <div
          :if={@current_user.role == :admin && @selected_file}
          class="flex items-start gap-1.5 text-[11px] font-mono text-muted break-all leading-snug"
        >
          <.icon name="lucide-file" class="w-3 h-3 flex-shrink-0 mt-0.5 text-line" />
          {relative_path(@selected_file.path, @library)}
        </div>
      </footer>
    </.page>

    <%!-- Identify Dialog --%>
    <%= if @current_user.role == :admin && @show_identify_dialog do %>
      <.live_component module={StashixWeb.IdentifyComponent} id="identify-book" target={@book} />
    <% end %>

    <%!-- Edit Metadata Dialog --%>
    <.live_component
      :if={@current_user.role == :admin && @show_edit_dialog}
      module={StashixWeb.BookEditComponent}
      id="edit-book"
      book={@book}
      all_publishers={@all_publishers}
      file_path={@selected_file && relative_path(@selected_file.path, @library)}
    />
    """
  end

  attr :book, :map, required: true
  attr :annotations, :list, required: true

  # The reader's own highlights, notes and bookmarks in this book; each opens
  # the reader there (`?at=`).
  defp highlights(assigns) do
    ~H"""
    <section id="book-highlights" class="max-w-3xl" aria-labelledby="book-highlights-title">
      <div class="flex items-baseline gap-3 mb-3">
        <h2 id="book-highlights-title" class="font-display font-black uppercase tracking-wide text-xl text-fg">
          {gettext("Your highlights")}
          <span class="ml-1 text-muted font-bold text-base tabular-nums">{length(@annotations)}</span>
        </h2>
        <span class="ml-auto text-xs text-muted">{gettext("Export")}</span>
        <a
          href={~p"/api/books/#{@book.id}/annotations/export?format=md"}
          class="text-xs text-fg-soft hover:text-fg underline"
        >
          Markdown
        </a>
        <a
          href={~p"/api/books/#{@book.id}/annotations/export?format=json"}
          class="text-xs text-fg-soft hover:text-fg underline"
        >
          JSON
        </a>
      </div>
      <ReaderAnnotations.annotation_list book={@book} annotations={@annotations} />
    </section>
    """
  end
end
