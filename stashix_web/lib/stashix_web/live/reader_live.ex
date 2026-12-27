# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.ReaderLive do
  use StashixWeb, :live_view

  alias Stashix.{Accounts, Formatters, Library, Media.Extractor, Slug}
  alias StashixWeb.Live.{CanonicalUrl, ReaderAnnotations}

  # Signed in, or a share link's guest (see Hooks :reader): `@share` is then
  # %{token: _}, progress is never saved, annotations are off and every link
  # stays under /share/:token.
  on_mount {StashixWeb.Live.Hooks, :reader}

  @progress_debounce_ms 2_000
  @annotation_events ~w(annotate annotation_color annotation_edit annotation_note annotation_cancel annotation_delete)
  # What a share link's guest may not do: everything that writes as a user.
  @guest_blocked @annotation_events ++ ~w(toggle_mark toggle_bookmark open_panel annotation_goto)

  @impl true
  def mount(%{"id" => param} = params, _session, socket) do
    id = Slug.resolve!(Stashix.Library.Book, param)
    book = Library.get_book!(socket.assigns.access, id) |> Stashix.Repo.preload([:files, :series])
    format = params["format"] && String.to_existing_atom(params["format"])

    # Text books open in the text reader; this one only shows pages.
    if Library.text_book_file(book, format) do
      query = Map.take(params, ["format", "page", "at", "panel", "q", "incognito", "pos", "cfi"])
      {:ok, push_navigate(socket, to: read_path(socket.assigns.share, param, query, :text), replace: true)}
    else
      mount_pages(book, format, params, socket)
    end
  end

  defp mount_pages(book, format, params, socket) do
    id = book.id
    book_file = Library.get_preferred_book_file(book, format)

    pages =
      if book_file do
        case Extractor.cached_pages(book_file.path) do
          {:ok, p} -> p
          _ -> []
        end
      else
        []
      end

    book = sync_page_count(book, length(pages))
    book_format = book_file && to_string(book_file.format)

    user = socket.assigns.current_user
    guest = socket.assigns.share != nil
    progress = if !guest, do: Library.get_progress(user.id, id)

    # ?page=0 starts over; ?at=<annotation> opens on its page; incognito
    # keeps its place in the URL (?pos=, see sync_url/1) rather than saving it.
    # A guest always reads incognito.
    at = !guest && params["at"] && Stashix.Annotations.get(user.id, params["at"])
    incognito = guest or params["incognito"] == "1"
    incognito_pos = incognito && parse_pos(params["pos"])

    current_page =
      cond do
        params["page"] == "0" -> 0
        match?(%{locator: %{"page" => p}} when is_integer(p), at) and at.book_id == id -> at.locator["page"]
        incognito_pos -> incognito_pos
        true -> (progress && progress.current_page) || 0
      end
      |> min(max(length(pages) - 1, 0))

    {_prev_book, next_book} = Library.get_adjacent_books(socket.assigns.access, book)
    volume_counts = Library.series_volume_counts(socket.assigns.access, book)

    settings = user.reader_settings || %{}
    page_layout = Map.get(settings, "page_layout", "single")
    direction = Map.get(settings, "direction", "ltr")
    fit_mode = Map.get(settings, "fit_mode", "page")

    socket = CanonicalUrl.attach(socket, :book)

    {:ok,
     assign(socket,
       page_title: gettext("Reading: %{title}", title: book.title),
       book: book,
       book_format: book_format,
       pages: pages,
       page_count: length(pages),
       current_page: current_page,
       at_end: false,
       next_book: next_book,
       volume_counts: volume_counts,
       next_href: next_book && next_href(socket.assigns.share, user.id, next_book, incognito),
       # ?incognito=1: read without saving progress (see save_progress/1).
       incognito: incognito,
       page_layout: page_layout,
       direction: direction,
       fit_mode: fit_mode,
       data_saver: Accounts.User.ui_setting(user, "data_saver") == "on",
       overlay_visible: true,
       save_timer: nil,
       book_file: book_file,
       # Notes panel open (kept in the URL, ?panel=notes, so a reload
       # reopens it); mark mode (drag a region on the page).
       panel: if(params["panel"] == "notes", do: "notes"),
       format_param: params["format"],
       marking: false
     )
     |> ReaderAnnotations.init(), layout: false}
  end

  # Nothing to do: the URL only carries what sync_url/1 put there. Patching
  # needs this defined.
  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  defp sync_url_if(%{assigns: %{panel: panel}} = socket, panel), do: socket
  defp sync_url_if(socket, _was), do: sync_url(socket)

  # Puts the open panel in the URL, replacing the entry, so a reload reopens
  # it. One-shot params (?page=0, ?at=) are dropped: a reload resumes from
  # saved progress instead, or, incognito, from the page kept in ?pos=.
  defp sync_url(socket) do
    %{book: book, format_param: format, panel: panel, incognito: incognito, current_page: page} = socket.assigns

    query =
      Enum.reject(
        [format: format, panel: panel, incognito: incognito && 1, pos: incognito && page > 0 && page],
        &(elem(&1, 1) in [nil, false])
      )

    push_patch(socket, to: read_path(socket.assigns.share, book, query, :pages), replace: true)
  end

  @doc """
  A reader's path: `/read/...` when signed in, `/share/:token/read/...` for
  a share link's guest. `kind` is `:pages` or `:text`. Shared with
  TextReaderLive.
  """
  def read_path(share, book, query, kind) do
    base =
      case share do
        nil -> ~p"/read/#{book}"
        %{token: token} -> ~p"/share/#{token}/read/#{book}"
      end

    base = if kind == :text, do: base <> "/text", else: base
    if query == [] or query == %{}, do: base, else: base <> "?" <> Plug.Conn.Query.encode(query)
  end

  @impl true
  # A share link's guest writes nothing; the controls are hidden, this drops
  # the events if sent anyway (keyboard shortcuts).
  def handle_event(event, _params, %{assigns: %{share: %{}}} = socket) when event in @guest_blocked,
    do: {:noreply, socket}

  # Annotations (see `StashixWeb.Live.ReaderAnnotations`): regions on a page.
  def handle_event(event, params, socket) when event in @annotation_events do
    locator = fn p -> %{"type" => "image", "page" => p["page"], "rect" => p["rect"]} end
    params = Map.put(params, "fraction", fraction(params["page"], socket.assigns.page_count))

    panel = socket.assigns.panel

    # Writing a note opens the Notes panel: into the URL with it.
    case ReaderAnnotations.handle_event(event, params, socket, locator, socket.assigns.book_file) do
      :unhandled -> {:noreply, socket}
      {:reply, reply, socket} -> {:reply, reply, sync_url_if(socket, panel)}
      {:noreply, socket} -> {:noreply, sync_url_if(socket, panel)}
    end
  end

  # The layer hook asks once it is mounted.
  def handle_event("annotations_load", _params, socket), do: {:noreply, ReaderAnnotations.push_all(socket)}

  def handle_event("annotation_goto", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.annotations, &(&1.id == id)) do
      %{locator: %{"page" => page}} -> handle_event("goto_page", %{"page" => to_string(page)}, socket)
      _ -> {:noreply, socket}
    end
  end

  def handle_event("toggle_mark", _params, socket) do
    {:noreply, assign(socket, marking: !socket.assigns.marking, overlay_visible: true)}
  end

  # Bookmarks the page showing (the left one of a spread), or drops its bookmark.
  def handle_event("toggle_bookmark", _params, socket) do
    case bookmark_here(socket.assigns) do
      nil ->
        page = socket.assigns.current_page
        params = %{"kind" => "bookmark", "page" => page, "rect" => nil}
        {:reply, _, socket} = handle_event("annotate", params, socket)
        {:noreply, socket}

      %{id: id} ->
        handle_event("annotation_delete", %{"id" => id}, socket)
    end
  end

  def handle_event("open_panel", %{"panel" => "notes"}, socket) do
    panel = if socket.assigns.panel == "notes", do: nil, else: "notes"
    {:noreply, socket |> assign(panel: panel, overlay_visible: true) |> sync_url()}
  end

  def handle_event("close_panel", _params, socket), do: {:noreply, socket |> assign(:panel, nil) |> sync_url()}

  # The end card sits one step past the last page; stepping back just closes it.
  def handle_event("prev_page", _params, %{assigns: %{at_end: true}} = socket) do
    socket = assign(socket, :at_end, false)

    if webtoon?(socket.assigns),
      do: {:noreply, scroll_to(socket, socket.assigns.current_page)},
      else: {:noreply, socket}
  end

  # The webtoon strip scrolls natively, so page steps become scroll jumps; the
  # strip's scroll handler then reports the page back through "scroll_page".
  def handle_event("prev_page", _params, %{assigns: %{page_layout: "webtoon"}} = socket) do
    {:noreply, scroll_to(socket, max(socket.assigns.current_page - 1, 0))}
  end

  def handle_event("prev_page", _params, socket) do
    step = prev_step(socket.assigns.page_layout, socket.assigns.current_page)
    new_page = max(socket.assigns.current_page - step, 0)
    {:noreply, socket |> assign(:current_page, new_page) |> schedule_progress_save()}
  end

  # Paging forward again from the end card carries straight on into the next issue.
  def handle_event("next_page", _params, %{assigns: %{at_end: true, next_href: href}} = socket) do
    if href, do: {:noreply, push_navigate(socket, to: href, replace: true)}, else: {:noreply, socket}
  end

  def handle_event("next_page", _params, %{assigns: %{page_layout: "webtoon"}} = socket) do
    %{current_page: page, page_count: count} = socket.assigns
    {:noreply, scroll_to(socket, if(page >= count - 1, do: :end, else: page + 1))}
  end

  def handle_event("next_page", _params, socket) do
    if last_page_showing?(socket.assigns) do
      {:noreply, show_end(socket)}
    else
      step = next_step(socket.assigns.page_layout, socket.assigns.current_page)
      new_page = min(socket.assigns.current_page + step, socket.assigns.page_count - 1)
      {:noreply, socket |> assign(:current_page, new_page) |> schedule_progress_save()}
    end
  end

  def handle_event("goto_page", %{"page" => page_str}, socket) do
    page = String.to_integer(page_str)
    new_page = max(0, min(page, socket.assigns.page_count - 1))
    socket = socket |> assign(current_page: new_page, at_end: false) |> schedule_progress_save()
    if webtoon?(socket.assigns), do: {:noreply, scroll_to(socket, new_page)}, else: {:noreply, socket}
  end

  # Webtoon strip: the page under the reading line changed while scrolling.
  def handle_event("scroll_page", %{"page" => page}, socket) when is_integer(page) do
    new_page = max(0, min(page, socket.assigns.page_count - 1))

    if new_page == socket.assigns.current_page do
      {:noreply, socket}
    else
      {:noreply, socket |> assign(:current_page, new_page) |> schedule_progress_save()}
    end
  end

  # Webtoon strip: the space below the last page scrolled into or out of view.
  def handle_event("scroll_end", %{"visible" => true}, %{assigns: %{at_end: false, page_count: count}} = socket)
      when count > 0 do
    {:noreply, show_end(socket)}
  end

  def handle_event("scroll_end", %{"visible" => false}, socket) do
    {:noreply, assign(socket, :at_end, false)}
  end

  def handle_event("scroll_end", _params, socket), do: {:noreply, socket}

  # Scrolling down the strip tucks the bars away, like turning a page does not.
  def handle_event("set_overlay", %{"visible" => visible}, socket) when is_boolean(visible) do
    {:noreply, assign(socket, :overlay_visible, visible)}
  end

  # Leaving is an event rather than a plain link so the pending save lands before
  # the next page loads and reads it. The client picks how to get there (see the
  # "reader:exit" handler in app.js) so the reader never stays in the history.
  def handle_event("exit", %{"to" => to}, socket) when to in ["book", "series"] do
    path = exit_path(socket.assigns.share, socket.assigns.book, to)
    {:noreply, socket |> flush_progress() |> push_event("reader:exit", %{to: path})}
  end

  def handle_event("set_layout", %{"layout" => layout}, socket)
      when layout in ["single", "double", "cover", "webtoon"] do
    socket = assign(socket, page_layout: layout, at_end: false)
    save_reader_settings(socket)
    {:noreply, socket}
  end

  def handle_event("toggle_overlay", _params, socket) do
    {:noreply, assign(socket, overlay_visible: !socket.assigns.overlay_visible)}
  end

  def handle_event("set_fit", %{"mode" => mode}, socket)
      when mode in ["page", "width", "height"] do
    socket = assign(socket, fit_mode: mode)
    save_reader_settings(socket)
    {:noreply, socket}
  end

  def handle_event("toggle_direction", _params, socket) do
    new_dir = if socket.assigns.direction == "ltr", do: "rtl", else: "ltr"
    socket = assign(socket, :direction, new_dir)
    save_reader_settings(socket)
    {:noreply, socket}
  end

  def handle_info({:scan_progress, _}, socket), do: {:noreply, socket}
  def handle_info({:book_added, _}, socket), do: {:noreply, socket}
  def handle_info({:cover_updated, _}, socket), do: {:noreply, socket}

  @impl true
  def handle_info(:save_progress, socket) do
    {:noreply, save_progress(socket)}
  end

  # Incognito: the page goes in the URL only, so a reload comes back to it.
  defp save_progress(%{assigns: %{incognito: true}} = socket),
    do: socket |> assign(:save_timer, nil) |> sync_url()

  defp save_progress(socket) do
    page = socket.assigns.current_page

    if page > 0 do
      Library.update_progress(socket.assigns.access, socket.assigns.current_user.id, socket.assigns.book.id, page,
        locator: %{"type" => "image", "page" => page}
      )
    end

    assign(socket, :save_timer, nil)
  end

  # Writes a debounced save that is still pending; a no-op when nothing is waiting.
  defp flush_progress(%{assigns: %{save_timer: nil}} = socket), do: socket

  # Leaving an incognito read: nothing to keep, the URL goes with the reader.
  defp flush_progress(%{assigns: %{incognito: true}} = socket) do
    Process.cancel_timer(socket.assigns.save_timer)
    assign(socket, :save_timer, nil)
  end

  defp flush_progress(socket) do
    Process.cancel_timer(socket.assigns.save_timer)
    save_progress(socket)
  end

  # Read detection compares progress against book.page_count, so keep it equal to
  # what the reader can actually page through (stale scans, ComicInfo PageCount).
  defp sync_page_count(book, count) when count > 0 and book.page_count != count do
    case Library.update_book(book, %{page_count: count}) do
      {:ok, updated} -> updated
      _ -> book
    end
  end

  defp sync_page_count(book, _count), do: book

  defp parse_pos(pos) when is_binary(pos) do
    case Integer.parse(pos) do
      {n, ""} when n >= 0 -> n
      _ -> nil
    end
  end

  defp parse_pos(_pos), do: nil

  defp fraction(page, count) when is_integer(page) and count > 1, do: min(page / (count - 1), 1.0)
  defp fraction(_page, _count), do: 0.0

  # A bookmark on a page showing (both pages of a spread).
  defp bookmark_here(assigns) do
    pages = if spread?(assigns), do: [assigns.current_page, assigns.current_page + 1], else: [assigns.current_page]
    Enum.find(assigns.annotations, &(&1.kind == :bookmark and &1.locator["page"] in pages))
  end

  defp webtoon?(%{page_layout: layout}), do: layout == "webtoon"

  # Asks the strip's ReaderScroll hook to jump; `:end` lands on the end card.
  defp scroll_to(socket, page), do: push_event(socket, "reader:scroll-to", %{page: page})

  defp spread?(%{page_layout: layout, current_page: page, page_count: count}),
    do: (layout == "double" or (layout == "cover" and page > 0)) and page + 1 < count

  # Pages share the screen width in a spread layout, even a lone last page.
  defp half_page?(%{page_layout: layout, current_page: page}),
    do: layout == "double" or (layout == "cover" and page > 0)

  defp last_page_showing?(%{page_count: count} = assigns) do
    last_visible = assigns.current_page + if(spread?(assigns), do: 1, else: 0)
    count > 0 and last_visible >= count - 1
  end

  # Reaching the end card means the book is finished: save that now rather than on
  # the debounce, so the pages its buttons lead to already show it as read.
  defp show_end(socket) do
    if socket.assigns.save_timer, do: Process.cancel_timer(socket.assigns.save_timer)
    %{access: access, current_user: user, book: book, page_count: count} = socket.assigns
    last = max(count - 1, 0)

    unless socket.assigns.incognito do
      Library.update_progress(access, user.id, book.id, last,
        progression: 1.0,
        locator: %{"type" => "image", "page" => last}
      )
    end

    assign(socket, at_end: true, save_timer: nil)
  end

  @doc "Where the reader's exit button leads: the book's page, or its series'."
  # A share link's guest goes back to the link's page.
  def exit_path(%{token: token}, _book, _to), do: ~p"/share/#{token}"
  def exit_path(nil, book, "series") when book.series_id != nil, do: ~p"/series/#{book.series}"
  def exit_path(nil, book, _to), do: ~p"/book/#{book}"

  @doc """
  The link to read `next_book` after this one. A finished next book would
  resume on its last page, so it starts over instead; incognito carries on.
  Shared with TextReaderLive.
  """
  def next_href(%{} = share, _user_id, next_book, _incognito),
    do: read_path(share, slug_param(next_book), [], :pages)

  def next_href(nil, user_id, next_book, incognito) do
    progress = Library.get_progress(user_id, next_book.id)
    finished = progress && progress.progression >= 1
    query = Enum.reject([page: finished && 0, incognito: incognito && 1], &(elem(&1, 1) in [nil, false]))
    ~p"/read/#{slug_param(next_book)}?#{query}"
  end

  defp schedule_progress_save(socket) do
    if socket.assigns.save_timer, do: Process.cancel_timer(socket.assigns.save_timer)
    timer = Process.send_after(self(), :save_progress, @progress_debounce_ms)
    assign(socket, :save_timer, timer)
  end

  defp next_step("double", _page), do: 2
  defp next_step("cover", 0), do: 1
  defp next_step("cover", _page), do: 2
  defp next_step(_single, _page), do: 1

  defp prev_step("double", _page), do: 2
  defp prev_step("cover", 1), do: 1
  defp prev_step("cover", _page), do: 2
  defp prev_step(_single, _page), do: 1

  defp preload_offsets("double"), do: [2, 3, 4, -2]
  defp preload_offsets("cover"), do: [2, 3, 4, -2]
  defp preload_offsets(_single), do: [1, 2, -1]

  # A guest's choices last as long as the page.
  defp save_reader_settings(%{assigns: %{share: %{}}}), do: :ok

  defp save_reader_settings(socket) do
    user = socket.assigns.current_user

    settings = %{
      "page_layout" => socket.assigns.page_layout,
      "direction" => socket.assigns.direction,
      "fit_mode" => socket.assigns.fit_mode
    }

    Accounts.save_reader_settings(user, settings)
  end

  defp img_fit_style("width"), do: "width: 100%; height: auto; max-height: none; max-width: none;"

  defp img_fit_style("height"),
    do: "height: 100%; width: auto; max-height: none; max-width: none;"

  defp img_fit_style(_page), do: "max-height: 100%; max-width: 100%; width: auto; height: auto;"

  # The strip always fills its column; "fit width" widens the column to the screen.
  defp webtoon_column_class("width"), do: "w-full"
  defp webtoon_column_class(_fit), do: "w-full max-w-3xl"

  defp page_src(book, page, nil), do: "/api/books/#{book.id}/page/#{page}"
  defp page_src(book, page, format), do: "/api/books/#{book.id}/page/#{page}?format=#{format}"

  # PDF pages are rendered server-side, so offer them at a few widths and let
  # the browser pick from the layout (`page_sizes/2`) and the screen's pixel
  # ratio. Archive pages are stored images: one size.
  defp page_srcset(book, page, "pdf") do
    Enum.map_join(Extractor.pdf_widths(), ", ", &"#{page_src(book, page, "pdf")}&w=#{&1} #{&1}w")
  end

  defp page_srcset(_book, _page, _format), do: nil

  # Roughly how wide a page shows. Fit page / height is bounded by the screen
  # height (pages are about 2:3); a spread splits the width in two.
  defp page_sizes("webtoon", "width"), do: "100vw"
  defp page_sizes("webtoon", _fit), do: "min(100vw, 48rem)"
  defp page_sizes(layout, fit) when layout in ["double", "cover"], do: page_sizes_half(fit)
  defp page_sizes(_single, "width"), do: "100vw"
  defp page_sizes(_single, _fit), do: "min(100vw, 70vh)"

  defp page_sizes_half("width"), do: "50vw"
  defp page_sizes_half(_fit), do: "min(50vw, 70vh)"

  defp fit_modes do
    [
      {"page", gettext("Fit page"), "lucide-scan"},
      {"width", gettext("Fit width"), "lucide-move-horizontal"},
      {"height", gettext("Fit height"), "lucide-move-vertical"}
    ]
  end

  defp layout_icon("double"), do: "lucide-columns-2"
  defp layout_icon("cover"), do: "lucide-layout-panel-top"
  defp layout_icon("webtoon"), do: "lucide-gallery-vertical-end"
  defp layout_icon(_single), do: "lucide-rectangle-vertical"

  # Slider value text; the PageSlider hook swaps "__PAGE__" in data-valuetext
  # while dragging, before the server answers.
  defp page_valuetext(page, total), do: gettext("Page %{page} of %{total}", page: page, total: total)

  # What the live region says after a page turn.
  defp page_status(%{at_end: true}), do: gettext("End of issue")

  defp page_status(%{current_page: page, page_count: total} = assigns) do
    if spread?(assigns),
      do: gettext("Pages %{first}–%{last} of %{total}", first: page + 1, last: page + 2, total: total),
      else: page_valuetext(page + 1, total)
  end

  defp reader_title(book, volume_counts) do
    label = Formatters.book_number_label(book, volume_counts)
    series = book.series && book.series.name

    head = [series, label] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" ")

    cond do
      head == "" -> book.title
      book.title in [nil, "", series] -> head
      true -> "#{head}: #{book.title}"
    end
  end

  defp direction_label("rtl"), do: gettext("Reading direction: right to left")
  defp direction_label(_ltr), do: gettext("Reading direction: left to right")

  defp slider_fill(_page, count) when count <= 1, do: 100
  defp slider_fill(page, count), do: Float.round(page / (count - 1) * 100, 2)

  attr :book, :map, required: true
  attr :next_book, :map, default: nil
  attr :next_href, :string, default: nil
  attr :volume_counts, :map, default: %{}
  attr :guest, :boolean, default: false, doc: "a share link's guest: one way back, to the link"

  # The "ghost page" past the last one. It is pointer-events-none so the click
  # zones underneath keep working (left steps back, right carries on); only the
  # links take pointers, which ReaderZoom already leaves alone.
  def end_card(assigns) do
    assigns =
      assign(assigns,
        label: Formatters.book_number_label(assigns.book, assigns.volume_counts),
        next_label: assigns.next_book && Formatters.book_number_label(assigns.next_book, assigns.volume_counts)
      )

    ~H"""
    <div
      id="reader-end"
      class="reader-end absolute inset-0 z-20 pointer-events-none flex items-center justify-center px-6 py-16 overflow-hidden bg-canvas/85 backdrop-blur-md"
      role="region"
      aria-label={gettext("End of issue")}
    >
      <div class="halftone absolute inset-0" aria-hidden="true"></div>
      <.ghost_numeral class="absolute -right-6 -bottom-12 text-[16rem] md:text-[26rem]">
        {if @next_book, do: String.trim_leading(@next_label || "", "#"), else: gettext("END")}
      </.ghost_numeral>

      <div class="relative flex flex-col sm:flex-row items-center gap-7 sm:gap-12 max-w-3xl">
        <%!-- The page that isn't there: next cover, or a hollow one with a ghost in it --%>
        <%= if @next_book do %>
          <.link
            navigate={@next_href}
            replace
            class="reader-end-page pointer-events-auto relative block w-28 sm:w-48 flex-shrink-0 aspect-[2/3] rounded-sm bg-surface"
            aria-label={gettext("Read next issue %{number}", number: @next_label)}
          >
            <img
              src={~p"/api/books/#{@next_book.id}/cover?s=m"}
              alt=""
              class="w-full h-full object-cover rounded-sm"
              onerror="this.style.display='none'"
              draggable="false"
            />
            <.sticker size="md" tilt={false} class="reader-end-sticker absolute -top-3 -left-4">
              {gettext("Next %{number}", number: @next_label)}
            </.sticker>
          </.link>
        <% else %>
          <div class="reader-end-page reader-end-hollow relative flex items-center justify-center w-28 sm:w-48 flex-shrink-0 aspect-[2/3] rounded-sm">
            <.icon name="lucide-ghost" class="reader-end-ghost w-12 h-12 sm:w-20 sm:h-20 text-ink" />
          </div>
        <% end %>

        <div class="min-w-0 text-center sm:text-left">
          <.eyebrow class="rise" style="--i:1">
            {if @label, do: gettext("End of issue %{number}", number: @label), else: gettext("End of the book")}
            <span class="reader-end-stamp ml-2 inline-flex items-center gap-1 px-1.5 py-px border-2 border-ink text-ink rounded-sm">
              <.icon name="lucide-check" class="w-3 h-3" /> {gettext("Read")}
            </span>
          </.eyebrow>

          <.display_heading size="hero" class="rise mt-3" style="--i:2">
            {if @next_book, do: gettext("To be continued"), else: gettext("The End")}
          </.display_heading>

          <%!-- Narration box, as lettered in the gutter of a last panel --%>
          <p
            class="rise reader-end-caption inline-block mt-5 px-3 py-1.5 bg-ink text-zinc-950 text-sm font-semibold"
            style="--i:3"
          >
            <%= cond do %>
              <% @next_book -> %>
                {gettext("Meanwhile, in issue %{number}…", number: @next_label)}
              <% @book.series -> %>
                {gettext("That was the last one. Nothing past here but ghosts.")}
              <% true -> %>
                {gettext("And they all closed the book. Nothing past here but ghosts.")}
            <% end %>
          </p>

          <div class="rise flex flex-wrap items-center justify-center sm:justify-start gap-x-4 gap-y-4 mt-7" style="--i:4">
            <.ink_button :if={@next_book} navigate={@next_href} replace class="pointer-events-auto">
              {gettext("Next issue")} <span class="text-ink">{@next_label}</span>
              <.icon name="lucide-arrow-right" class="w-4 h-4" />
            </.ink_button>
            <.ink_button
              :if={@guest}
              variant={if @next_book, do: "ghost", else: "primary"}
              phx-click="exit"
              phx-value-to="book"
              class={["pointer-events-auto", if(@next_book, do: "reader-end-alt", else: "order-first")]}
            >
              <.icon name="lucide-arrow-left" class="w-4 h-4" /> {gettext("Back to the shared page")}
            </.ink_button>
            <.ink_button
              :if={!@guest}
              variant="ghost"
              phx-click="exit"
              phx-value-to="book"
              class="reader-end-alt pointer-events-auto"
            >
              <.icon name="lucide-book-open" class="w-4 h-4" /> {gettext("Issue page")}
            </.ink_button>
            <.ink_button
              :if={@book.series && !@guest}
              variant={if @next_book, do: "ghost", else: "primary"}
              phx-click="exit"
              phx-value-to="series"
              class={["pointer-events-auto", if(@next_book, do: "reader-end-alt", else: "order-first")]}
            >
              <.icon name="lucide-library" class="w-4 h-4" /> {gettext("Back to series")}
            </.ink_button>
          </div>

          <p
            class="rise hidden sm:flex items-center gap-2 mt-6 text-[11px] tracking-[0.16em] uppercase text-muted"
            style="--i:5"
          >
            <span :if={@next_book}><kbd class="text-fg-soft">→</kbd> {gettext("keep reading")}</span>
            <span :if={@next_book} class="text-fg/25">/</span>
            <span><kbd class="text-fg-soft">←</kbd> {gettext("last page")}</span>
          </p>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- No <html>/<head>/<body> here: the :browser pipeline already wraps
         every LiveView in the root layout, which supplies the document, the
         csrf token and app.js. Emitting a second full document nested inside
         it made the browser hoist a duplicate <script src="app.js">, which
         booted a second LiveSocket ("Cannot bind multiple views to the same
         DOM element") and mounted every hook twice. Two ReaderZoom instances
         on one element is what kept snapping the zoom back to 1. --%>
    <style>
      html, body { margin: 0; padding: 0; height: 100%; overflow: hidden; }
      /* The reader is dark in every theme, the reserved scrollbar gutter too. */
      html { background: #000; }
      .reader-page { cursor: pointer; user-select: none; }
      /* Own the touch gestures: without this the browser runs its native
         pinch-zoom on the same fingers and the page jitters. Must be CSS,
         not an inline style -- LiveView's DOM patch strips those. */
      #reading-area { touch-action: none; }
      .reader-zone-left { cursor: w-resize; }
      .reader-zone-right { cursor: e-resize; }
      /* Unloaded pages hold some height, so lazy loading does not see the
         whole strip in view at once and the resume jump lands near its page. */
      .webtoon-page { display: block; width: 100%; height: auto; min-height: 60vh; background: rgb(24 24 27); }
      .webtoon-page[data-loaded] { min-height: 0; background: none; }
    </style>
    <div
      class="scheme-dark relative bg-black text-fg"
      style="height: 100dvh;"
      id="reader-container"
      phx-hook="ReaderKeyboard"
    >
      <%!-- Top bar overlay --%>
      <header
        aria-label={gettext("Reader controls")}
        class={[
          "reader-bar reader-bar-top absolute top-0 left-0 right-0 z-30 flex items-center gap-3 px-3 sm:px-4 transition-transform duration-200",
          if(@overlay_visible, do: "translate-y-0", else: "-translate-y-full")
        ]}
        style="height: 48px;"
      >
        <h1 class="sr-only">{reader_title(@book, @volume_counts)}</h1>
        <%!-- Page turns are announced from here; screen readers ignore the
             first render and only speak when the text changes. --%>
        <p id="reader-page-status" class="sr-only" aria-live="polite" aria-atomic="true">
          {page_status(assigns)}
        </p>
        <%!-- Left: close, always to the book page --%>
        <button
          phx-click="exit"
          phx-value-to="book"
          title={gettext("Close reader")}
          class="group flex items-center gap-1.5 h-8 pl-1.5 pr-2.5 rounded-md text-muted hover:text-fg hover:bg-fg/10 font-display font-bold uppercase tracking-wide transition-colors whitespace-nowrap"
        >
          <.icon name="lucide-x" class="w-4 h-4 transition-transform group-hover:rotate-90" />
          <span class="hidden sm:inline">{gettext("Close")}</span>
        </button>

        <%!-- Center: issue sticker + series (or book) title --%>
        <div class="flex-1 min-w-0 flex items-center justify-center gap-2.5">
          <.sticker :if={lbl = Formatters.book_number_label(@book, @volume_counts)} class="flex-shrink-0">{lbl}</.sticker>
          <span class="truncate font-display font-extrabold uppercase tracking-wide text-lg leading-none text-fg">
            {(@book.series && @book.series.name) || @book.title}
          </span>
        </div>

        <%!-- Right: controls + page counter --%>
        <div class="flex items-center gap-2 flex-shrink-0">
          <%!-- Notes, bookmark, mark mode; not for a share link's guest --%>
          <.segmented :if={!@share}>
            <.segment
              icon="lucide-notebook-pen"
              title={gettext("Notes")}
              active={@panel == "notes"}
              phx-click="open_panel"
              phx-value-panel="notes"
            />
            <.segment
              id="bookmark-toggle"
              icon={if bookmark_here(assigns), do: "lucide-bookmark-check", else: "lucide-bookmark"}
              title={if bookmark_here(assigns), do: gettext("Remove bookmark"), else: gettext("Bookmark this page")}
              aria-label={gettext("Bookmark this page")}
              active={bookmark_here(assigns) != nil}
              phx-click="toggle_bookmark"
            />
            <.segment
              id="mark-toggle"
              icon="lucide-highlighter"
              title={if @marking, do: gettext("Stop marking (Esc)"), else: gettext("Mark a region")}
              aria-label={gettext("Mark a region")}
              active={@marking}
              phx-click="toggle_mark"
            />
          </.segmented>

          <%!-- View menu: layout, plus fit and direction on small screens.
               Modal, so the tap that closes it does not also turn the page. --%>
          <.ink_menu id="reader-view-menu" modal panel_class="w-60" class="ink-segmented group">
            <:trigger
              title={gettext("View options")}
              class={[
                segment_class(false),
                "gap-1.5 px-2.5 group-data-[open]:bg-violet-600! group-data-[open]:text-white!"
              ]}
            >
              <.icon name={layout_icon(@page_layout)} class="w-4 h-4 flex-shrink-0" />
              <span class="hidden md:inline font-display font-bold uppercase tracking-wide text-sm">{gettext("View")}</span>
              <.icon
                name="lucide-chevron-down"
                class="w-3 h-3 flex-shrink-0 transition-transform group-data-[open]:rotate-180"
              />
            </:trigger>

            <.menu_label>{gettext("Layout")}</.menu_label>
            <.menu_item
              :for={
                {layout, label} <- [
                  {"single", gettext("Single page")},
                  {"double", gettext("Facing pages")},
                  {"cover", gettext("Facing, cover first")},
                  {"webtoon", gettext("Webtoon (scroll)")}
                ]
              }
              icon={layout_icon(layout)}
              active={@page_layout == layout}
              phx-click="set_layout"
              phx-value-layout={layout}
            >
              {label}
            </.menu_item>

            <div class="sm:hidden">
              <.menu_label class="mt-2">{gettext("Fit")}</.menu_label>
              <.menu_item
                :for={{mode, label, icon} <- fit_modes()}
                icon={icon}
                active={@fit_mode == mode}
                phx-click="set_fit"
                phx-value-mode={mode}
              >
                {label}
              </.menu_item>

              <div :if={@page_layout != "webtoon"}>
                <.menu_label class="mt-2">{gettext("Direction")}</.menu_label>
                <.menu_item
                  icon={if @direction == "ltr", do: "lucide-arrow-right", else: "lucide-arrow-left"}
                  phx-click="toggle_direction"
                  aria-label={direction_label(@direction)}
                >
                  {if @direction == "ltr", do: gettext("Left to right"), else: gettext("Right to left")}
                </.menu_item>
              </div>
            </div>
          </.ink_menu>

          <%!-- Fit mode --%>
          <.segmented class="hidden sm:flex">
            <.segment
              :for={{mode, label, icon} <- fit_modes()}
              icon={icon}
              title={label}
              active={@fit_mode == mode}
              phx-click="set_fit"
              phx-value-mode={mode}
            />
          </.segmented>

          <%!-- Direction toggle; the webtoon strip only runs top to bottom --%>
          <.segmented :if={@page_layout != "webtoon"} class="hidden sm:flex">
            <.segment
              title={gettext("Toggle reading direction (LTR/RTL)")}
              aria-label={direction_label(@direction)}
              phx-click="toggle_direction"
              class="gap-1 px-2.5 font-display font-bold tracking-wide text-sm"
            >
              {@direction |> String.upcase()}
              <.icon
                name={if @direction == "ltr", do: "lucide-arrow-right", else: "lucide-arrow-left"}
                class="w-3.5 h-3.5 text-ink"
              />
            </.segment>
          </.segmented>

          <%!-- Page counter --%>
          <p class="min-w-[3.25rem] text-right tabular-nums leading-none whitespace-nowrap">
            <%= if @at_end do %>
              <span class="font-display font-black uppercase tracking-wide text-xl text-ink">{gettext("End")}</span>
            <% else %>
              <span class="font-display font-black text-xl text-fg">{@current_page + 1}</span>
              <span class="text-muted text-xs"> / {@page_count}</span>
            <% end %>
          </p>
        </div>
      </header>

      <%!-- Webtoon: every page in one vertical strip, scrolled natively. The
           ReaderScroll hook reports the page under the reading line, flags
           the end card scrolling into view, and turns taps into the overlay
           toggle. The strip itself is phx-update="ignore" so patches leave
           the loaded images (and their data-loaded flags) alone. --%>
      <main
        :if={@page_layout == "webtoon"}
        id="webtoon-area"
        class="absolute inset-0 overflow-y-auto overflow-x-hidden overscroll-contain select-none"
        phx-hook="ReaderScroll"
        data-start={@current_page}
        data-overlay={to_string(@overlay_visible)}
      >
        <div class={["mx-auto", webtoon_column_class(@fit_mode)]}>
          <div id="webtoon-strip" phx-update="ignore">
            <img
              :for={page <- 0..(@page_count - 1)//1}
              class="webtoon-page"
              data-page={page}
              src={page_src(@book, page, @book_format)}
              srcset={page_srcset(@book, page, @book_format)}
              sizes={page_sizes("webtoon", @fit_mode)}
              alt={"Page #{page + 1}"}
              loading="lazy"
              decoding="async"
              draggable="false"
              onload="this.dataset.loaded=''"
              onerror="this.dataset.loaded=''"
            />
          </div>
        </div>
        <div id="webtoon-end" class="relative" style="height: 100dvh;">
          <.end_card
            :if={@at_end}
            book={@book}
            next_book={@next_book}
            next_href={@next_href}
            volume_counts={@volume_counts}
            guest={@share != nil}
          />
        </div>
      </main>

      <%!-- Reading area (full viewport) --%>
      <main
        :if={@page_layout != "webtoon"}
        class="absolute inset-0 overflow-hidden select-none"
        id="reading-area"
        phx-hook="ReaderZoom"
      >
        <%!-- Click zones. These carry data-action, not phx-click: the
             ReaderZoom hook owns every pointer interaction in the reading
             area (tap to navigate, double tap to zoom, drag to pan, pinch)
             and pushes the event itself once it knows which gesture it
             was. Side-zone taps fire immediately; only the centre zone
             waits, since that is where double tap to zoom lives. --%>
        <%!-- Click zone: left (prev in LTR, next in RTL) --%>
        <div
          class="absolute left-0 top-0 bottom-0 z-10 reader-zone-left reader-click-zone"
          style="width: 22%;"
          data-action={if @direction == "ltr", do: "prev_page", else: "next_page"}
        />

        <%!-- Click zone: center (toggle overlay) --%>
        <div
          class="absolute top-0 bottom-0 z-10 reader-zone-center reader-click-zone"
          style="left: 22%; width: 56%; cursor: default;"
          data-action="toggle_overlay"
        />

        <%!-- Click zone: right (next in LTR, prev in RTL) --%>
        <div
          class="absolute right-0 top-0 bottom-0 z-10 reader-zone-right reader-click-zone"
          style="width: 22%;"
          data-action={if @direction == "ltr", do: "next_page", else: "prev_page"}
        />

        <%!-- Floating zoom controls --%>
        <div
          class={[
            "absolute transition-transform duration-200",
            if(@overlay_visible, do: "translate-x-0", else: "translate-x-[calc(100%+16px)]")
          ]}
          style="top: 64px; right: 16px; z-index: 25;"
        >
          <.segmented vertical class="reader-ctl-float">
            <.segment
              icon="lucide-plus"
              title={gettext("Zoom in (+)")}
              onclick="window.dispatchEvent(new CustomEvent('reader:zoom-in'))"
            />
            <.segment
              icon="lucide-minus"
              title={gettext("Zoom out (-)")}
              onclick="window.dispatchEvent(new CustomEvent('reader:zoom-out'))"
            />
            <%!-- Zoom readout, filled in and shown by ReaderZoom while zoomed --%>
            <button
              id="reader-zoom-level"
              phx-update="ignore"
              onclick="window.dispatchEvent(new CustomEvent('reader:zoom-reset'))"
              title={gettext("Reset zoom (0)")}
              class="items-center justify-center h-7 min-w-8 px-1 font-display font-bold text-xs text-ink tabular-nums hover:bg-fg/10 transition-colors"
              style="display: none;"
            ></button>
          </.segmented>
        </div>

        <%!-- Pages --%>
        <div
          id="reader-pages"
          class={[
            "flex items-center justify-center h-full",
            if(@direction == "rtl", do: "flex-row-reverse", else: "flex-row")
          ]}
          style="transform-origin: center; will-change: transform;"
        >
          <div
            class="relative flex items-center justify-center h-full"
            style={if half_page?(assigns), do: "max-width: 50%", else: "max-width: 100%"}
          >
            <div
              class="absolute inset-0 flex items-center justify-center pointer-events-none"
              style="display: flex;"
            >
              <.icon name="lucide-loader-circle" class="animate-spin h-8 w-8 text-ink/50" />
            </div>
            <img
              id="reader-page-main"
              data-page={@current_page}
              phx-hook="PageImage"
              data-fit={@fit_mode}
              data-half={half_page?(assigns) && "true"}
              src={
                "/api/books/#{@book.id}/page/#{@current_page}#{if @book_format, do: "?format=#{@book_format}", else: ""}"
              }
              srcset={page_srcset(@book, @current_page, @book_format)}
              sizes={page_sizes(@page_layout, @fit_mode)}
              alt={"Page #{@current_page + 1}"}
              class="object-contain"
              style={"#{img_fit_style(@fit_mode)} opacity: 0; transition: opacity 0.15s ease;"}
              draggable="false"
            />
          </div>
          <%= if spread?(assigns) do %>
            <div class="relative flex items-center justify-center h-full" style="max-width: 50%">
              <div
                class="absolute inset-0 flex items-center justify-center pointer-events-none"
                style="display: flex;"
              >
                <.icon name="lucide-loader-circle" class="animate-spin h-8 w-8 text-ink/50" />
              </div>
              <img
                id="reader-page-second"
                data-page={@current_page + 1}
                phx-hook="PageImage"
                data-fit={@fit_mode}
                data-half={half_page?(assigns) && "true"}
                src={
                  "/api/books/#{@book.id}/page/#{@current_page + 1}#{if @book_format, do: "?format=#{@book_format}", else: ""}"
                }
                srcset={page_srcset(@book, @current_page + 1, @book_format)}
                sizes={page_sizes(@page_layout, @fit_mode)}
                alt={"Page #{@current_page + 2}"}
                class="object-contain"
                style={"#{img_fit_style(@fit_mode)} opacity: 0; transition: opacity 0.15s ease;"}
                draggable="false"
              />
            </div>
          <% end %>
        </div>

        <.end_card
          :if={@at_end}
          book={@book}
          next_book={@next_book}
          next_href={@next_href}
          volume_counts={@volume_counts}
          guest={@share != nil}
        />

        <%!-- Preload adjacent pages, unless the reader is saving data --%>
        <div :if={!@data_saver} id="reader-preload" class="hidden" aria-hidden="true">
          <%= for offset <- preload_offsets(@page_layout) do %>
            <% p = @current_page + offset %>
            <%= if p >= 0 && p < @page_count do %>
              <img
                src={"/api/books/#{@book.id}/page/#{p}#{if @book_format, do: "?format=#{@book_format}", else: ""}"}
                srcset={page_srcset(@book, p, @book_format)}
                sizes={page_sizes(@page_layout, @fit_mode)}
              />
            <% end %>
          <% end %>
        </div>
      </main>

      <%!-- Region highlights over the pages; takes the pointer in mark mode
           only. Its boxes and the bar are the hook's. --%>
      <div
        id="annot-layer"
        class="img-annot-layer"
        phx-hook="ImageAnnotations"
        phx-update="ignore"
        data-mark={to_string(@marking)}
      >
      </div>
      <p
        :if={@marking}
        class="absolute z-30 left-1/2 -translate-x-1/2 bottom-16 px-3 py-1.5 rounded-md bg-ink text-zinc-950 text-sm font-semibold pointer-events-none"
      >
        {gettext("Drag a box on the page to mark it")}
      </p>

      <aside
        :if={@panel == "notes"}
        id="reader-notes-panel"
        class="absolute z-40 inset-x-0 bottom-0 top-[45dvh] sm:top-12 sm:right-auto sm:w-80 flex flex-col bg-zinc-950/95 backdrop-blur-md ring-1 ring-fg/10"
        aria-label={gettext("Notes")}
      >
        <div class="flex items-center px-4 py-2 border-b border-fg/10">
          <span class="font-display font-bold uppercase tracking-wide text-sm text-fg">{gettext("Notes")}</span>
          <button
            phx-click="close_panel"
            title={gettext("Close")}
            class="ml-auto p-1.5 rounded-md text-muted hover:text-fg hover:bg-fg/10"
          >
            <.icon name="lucide-x" class="w-4 h-4" />
          </button>
        </div>
        <ReaderAnnotations.notes_list annotations={@annotations} editing_note={@editing_note} book={@book} />
      </aside>

      <%!-- Bottom bar: scrubber --%>
      <nav
        aria-label={gettext("Page navigation")}
        class={[
          "reader-bar reader-bar-bottom absolute bottom-0 left-0 right-0 z-30 px-4 py-2.5 transition-transform duration-200",
          if(@overlay_visible, do: "translate-y-0", else: "translate-y-full")
        ]}
      >
        <div class="flex items-center gap-4">
          <div class="min-w-8 flex items-center justify-end gap-1.5 sm:gap-3">
            <span
              :if={@incognito && !@share}
              id="reader-incognito"
              title={gettext("Incognito: progress is not saved")}
              class="text-ink"
            >
              <.icon name="lucide-hat-glasses" class="w-5 h-5" />
              <span class="sr-only">{gettext("Incognito: progress is not saved")}</span>
            </span>
            <span class="font-display font-black text-xl leading-none text-fg tabular-nums">
              {@current_page + 1}
            </span>
          </div>
          <div class="relative flex-1 flex items-center">
            <input
              id="page-slider"
              type="range"
              min="0"
              max={@page_count - 1}
              value={@current_page}
              phx-hook="PageSlider"
              aria-label={gettext("Page")}
              aria-valuetext={page_valuetext(@current_page + 1, @page_count)}
              data-valuetext={page_valuetext("__PAGE__", @page_count)}
              class="reader-slider w-full"
              style={"--fill: #{slider_fill(@current_page, @page_count)}%"}
            />
            <ReaderAnnotations.slider_marks annotations={@annotations} page_count={@page_count} />
          </div>
          <span class="w-8 font-display font-bold text-base leading-none text-muted tabular-nums">
            {@page_count}
          </span>
        </div>
      </nav>
    </div>
    """
  end
end
