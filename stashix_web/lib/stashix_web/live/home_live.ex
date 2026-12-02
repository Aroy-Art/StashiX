# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.HomeLive do
  use StashixWeb, :live_view

  import StashixWeb.CollectionComponents, only: [collection_card: 1, count_stats: 3, view_all: 1]

  alias Stashix.Library

  on_mount {StashixWeb.Live.Hooks, :require_auth}

  @refresh_ms 1_000

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    access = socket.assigns.browse_access
    libraries = socket.assigns.sidebar_libraries

    libraries_data = Enum.map(libraries, &load_library_data(access, &1))
    continue_reading = Library.in_progress_books(access, user.id, 20)
    next_issue = Library.next_issue_books(access, user.id, 20)

    total_books = Library.count_all_books(access: access, type: "standalone")
    total_issues = Library.count_all_books(access: access, type: "issue")
    total_series = Library.count_all_series(access: access)

    {:ok,
     assign(socket,
       page_title: gettext("Home"),
       libraries_data: libraries_data,
       continue_reading: continue_reading,
       next_issue: next_issue,
       scan_progress: %{},
       refresh_scheduled: false,
       total_books: total_books,
       total_issues: total_issues,
       total_series: total_series,
       recent_library: saved_recent_library(user, libraries_data)
     )
     |> assign_recent()
     |> assign_picks()
     |> assign_home_collections()}
  end

  # The user's collections, most recently changed first, unless turned off
  # in Settings (`home_collections`).
  defp assign_home_collections(socket) do
    %{current_user: user, access: access} = socket.assigns

    collections =
      if Stashix.Accounts.User.ui_setting(user, "home_collections") == "on" do
        user
        |> Stashix.Collections.list_for(access)
        |> Enum.filter(& &1.own?)
        |> Enum.sort_by(& &1.collection.updated_at, {:desc, DateTime})
        |> Enum.take(12)
      else
        []
      end

    assign(socket, home_collections: collections)
  end

  @recent_limit 20

  # The recent shelves draw from every library unless one is picked in the
  # dropdown above them. The pick is kept in the user's settings.
  defp assign_recent(socket) do
    %{browse_access: access, recent_library: library, books_mode: books_mode} = socket.assigns

    # Prose libraries have no issues: one shelf holds every book.
    recent_books = Library.recent_books(access, library, @recent_limit, if(!books_mode, do: "standalone"))
    recent_issues = if(books_mode, do: [], else: Library.recent_issues(access, library, @recent_limit))

    assign(socket,
      recent_series: Library.recent_series(access, library, @recent_limit),
      recent_books: recent_books,
      recent_issues: recent_issues,
      progress_map:
        Library.progress_map(socket.assigns.current_user.id, Enum.map(recent_books ++ recent_issues, & &1.id))
    )
  end

  @doc false
  # Books marked read from a card menu or the selection bar: the reading
  # queues follow (the shelves' marks come from `progress_map`, see
  # StashixWeb.Live.Hooks).
  def read_changed(socket) do
    %{browse_access: access, current_user: user} = socket.assigns

    assign(socket,
      continue_reading: Library.in_progress_books(access, user.id, 20),
      next_issue: Library.next_issue_books(access, user.id, 20)
    )
  end

  # nil when nothing is saved or the saved library is gone or out of reach.
  defp saved_recent_library(user, libraries_data) do
    find_library(libraries_data, Map.get(user.ui_settings || %{}, "home_library"))
  end

  defp find_library(libraries_data, id) do
    Enum.find_value(libraries_data, fn %{library: lib} -> to_string(lib.id) == id && lib.id end)
  end

  @impl true
  def handle_event("filter_recent", %{"value" => value}, socket) do
    %{current_user: user, libraries_data: libraries_data} = socket.assigns
    library = find_library(libraries_data, value)

    socket =
      case Stashix.Accounts.update_ui_settings(user, %{"home_library" => to_string(library || "")}) do
        {:ok, user} -> assign(socket, current_user: user)
        {:error, _} -> socket
      end

    {:noreply, socket |> assign(recent_library: library) |> assign_recent()}
  end

  # The spotlight and the "start reading" picks are random, and mount runs
  # twice per visit: once for the static HTML, once when the socket connects.
  # Picking in both showed one book for a moment and then swapped it for
  # another. So nothing is picked for the static render (the hero shows a
  # placeholder of the same size instead), and what is picked on connect is
  # kept for the rest of the visit, scans included.
  defp assign_picks(socket) do
    %{libraries_data: libraries_data, continue_reading: continue_reading} = socket.assigns
    spotlight = socket.assigns[:spotlight]
    picks = socket.assigns[:recommendations] || %{books: [], series: []}

    if connected?(socket) do
      assign(socket,
        picks_pending: false,
        spotlight: if(continue_reading == [], do: spotlight || pick_spotlight(libraries_data)),
        recommendations: if(picks == %{books: [], series: []}, do: pick_recommendations(libraries_data), else: picks)
      )
    else
      assign(socket, spotlight: nil, recommendations: picks, picks_pending: continue_reading == [])
    end
  end

  defp pick_spotlight(libraries_data) do
    all_books = Enum.flat_map(libraries_data, & &1.recent_books)
    all_series = Enum.flat_map(libraries_data, & &1.recent_series)

    candidates =
      Enum.map(all_books, &{:book, &1}) ++ Enum.map(all_series, &{:series, &1})

    case candidates do
      [] ->
        nil

      _ ->
        case Enum.random(candidates) do
          {:book, book} -> {:book, Stashix.Repo.preload(book, :series)}
          other -> other
        end
    end
  end

  defp pick_recommendations(libraries_data) do
    books =
      libraries_data
      |> Enum.flat_map(& &1.recent_books)
      |> Enum.shuffle()
      |> Enum.take(2)
      |> Stashix.Repo.preload(:series)

    series =
      libraries_data
      |> Enum.flat_map(& &1.recent_series)
      |> Enum.shuffle()
      |> Enum.take(2)

    %{books: books, series: series}
  end

  defp load_library_data(access, lib) do
    recent_standalone = Library.recent_books(access, lib.id, 20, "standalone")
    recent_issues = Library.recent_issues(access, lib.id, 20)
    cover_books = Enum.take(recent_standalone ++ recent_issues, 5)

    %{
      library: lib,
      book_count: Library.count_books(access, lib.id),
      series_count: Library.count_series(access, lib.id),
      issue_count: Library.count_issues(access, lib.id),
      total_size: Library.total_size(access, lib.id),
      cover_books: cover_books,
      recent_books: recent_standalone,
      recent_series: Library.recent_series(access, lib.id, 20),
      recent_issues: recent_issues
    }
  end

  @impl true
  def handle_info(
        {:scan_progress, %{library_id: lib_id, scanned: scanned, total: total, done: done, phase: phase, error: error}},
        socket
      ) do
    failed = phase == :failed

    socket =
      update(
        socket,
        :scan_progress,
        &Map.put(&1, lib_id, %{scanned: scanned, total: total, done: done, failed: failed, error: error})
      )

    if done do
      Process.send_after(self(), {:clear_scan_progress, lib_id}, if(failed, do: 8_000, else: 3_000))
    end

    {:noreply, socket}
  end

  def handle_info(
        {:scan_progress, %{library_id: lib_id, scanned: scanned, total: total, done: done}},
        socket
      ) do
    socket =
      update(
        socket,
        :scan_progress,
        &Map.put(&1, lib_id, %{scanned: scanned, total: total, done: done, failed: false})
      )

    if done do
      Process.send_after(self(), {:clear_scan_progress, lib_id}, 3_000)
    end

    {:noreply, socket}
  end

  def handle_info({:scan_progress, %{library_id: lib_id, scanned: scanned, total: total}}, socket) do
    {:noreply,
     update(
       socket,
       :scan_progress,
       &Map.put(&1, lib_id, %{scanned: scanned, total: total, done: false, failed: false})
     )}
  end

  def handle_info({:clear_scan_progress, lib_id}, socket) do
    {:noreply, update(socket, :scan_progress, &Map.delete(&1, lib_id))}
  end

  # A scan sends one of these per imported book; reloading for each one reran
  # every home query thousands of times per scan. Coalesce them into at most
  # one refresh per @refresh_ms.
  def handle_info({:book_added, _book}, %{assigns: %{refresh_scheduled: true}} = socket),
    do: {:noreply, socket}

  def handle_info({:book_added, _book}, socket) do
    Process.send_after(self(), :refresh_after_scan, @refresh_ms)
    {:noreply, assign(socket, refresh_scheduled: true)}
  end

  def handle_info(:refresh_after_scan, socket) do
    user = socket.assigns.current_user
    access = socket.assigns.browse_access
    libraries = socket.assigns.sidebar_libraries
    libraries_data = Enum.map(libraries, &load_library_data(access, &1))
    continue_reading = Library.in_progress_books(access, user.id, 20)

    {:noreply,
     assign(socket,
       refresh_scheduled: false,
       libraries_data: libraries_data,
       continue_reading: continue_reading,
       next_issue: Library.next_issue_books(access, user.id, 20),
       total_books: Library.count_all_books(access: access, type: "standalone"),
       total_issues: Library.count_all_books(access: access, type: "issue"),
       total_series: Library.count_all_series(access: access)
     )
     |> assign_recent()
     |> assign_picks()}
  end

  def handle_info({:cover_updated, _}, socket), do: {:noreply, socket}

  # What the hero shows: the book being read, else a random pick, else nothing.
  defp hero(%{continue_reading: [%{book: book, current_page: page, progression: read} | _]}) do
    series = loaded(book.series)
    count = series && Map.get(series, :issue_count)

    %{
      id: "home-hero-#{book.id}",
      eyebrow: gettext("Continue reading"),
      series: series,
      sticker: book.issue_number && "##{book.issue_number}",
      ghost: book.issue_number && to_string(book.issue_number),
      title: book.title,
      meta:
        Enum.reject(
          [
            book.issue_number && count && count > 0 &&
              gettext("Issue %{number} of %{count}", number: book.issue_number, count: count),
            book.page_count && book.page_count > 0 &&
              gettext("Page %{page} of %{count}", page: page + 1, count: book.page_count)
          ],
          &(&1 in [nil, false])
        ),
      progress: read,
      cover: StashixWeb.CoverUrl.book(book),
      to: ~p"/book/#{slug_param(book)}",
      primary: {gettext("Continue"), "lucide-play", ~p"/read/#{slug_param(book)}"},
      secondary: {gettext("Details"), ~p"/book/#{slug_param(book)}"}
    }
  end

  defp hero(%{spotlight: {:book, book}}) do
    %{
      id: "home-hero-#{book.id}",
      eyebrow: gettext("Discover"),
      series: loaded(book.series),
      sticker: book.issue_number && "##{book.issue_number}",
      ghost: book.issue_number && to_string(book.issue_number),
      title: book.title,
      meta:
        if(book.page_count && book.page_count > 0,
          do: [ngettext("1 page", "%{count} pages", book.page_count)],
          else: []
        ),
      progress: nil,
      cover: StashixWeb.CoverUrl.book(book),
      to: ~p"/book/#{slug_param(book)}",
      primary: {gettext("Start reading"), "lucide-play", ~p"/read/#{slug_param(book)}"},
      secondary: {gettext("Details"), ~p"/book/#{slug_param(book)}"}
    }
  end

  defp hero(%{spotlight: {:series, series}} = assigns) do
    %{
      id: "home-hero-#{series.id}",
      eyebrow: gettext("Discover a series"),
      series: nil,
      sticker: nil,
      ghost: series.issue_count && series.issue_count > 1 && to_string(series.issue_count),
      title: series.name,
      meta:
        Enum.reject(
          [
            series.issue_count && series_count_label(series.issue_count, assigns[:books_mode]),
            Stashix.Formatters.series_years(series)
          ],
          &is_nil/1
        ),
      progress: nil,
      cover: StashixWeb.CoverUrl.series(series),
      to: ~p"/series/#{slug_param(series)}",
      primary: {gettext("Browse series"), "lucide-library", ~p"/series/#{slug_param(series)}"},
      secondary: nil
    }
  end

  defp hero(_assigns), do: nil

  defp loaded(%Ecto.Association.NotLoaded{}), do: nil
  defp loaded(other), do: other

  attr :hero, :map, required: true

  defp home_hero(assigns) do
    ~H"""
    <header class="relative flex flex-col items-center sm:flex-row sm:items-end gap-7 sm:gap-12 pt-2">
      <.ghost_numeral :if={@hero.ghost} class="hidden sm:block absolute -top-4 right-0 text-[11rem] md:text-[14rem]">
        {@hero.ghost}
      </.ghost_numeral>

      <.link
        navigate={@hero.to}
        aria-label={@hero.title}
        class="rise relative block w-36 sm:w-44 flex-shrink-0 aspect-[2/3] rounded-md overflow-hidden bg-raised ring-1 ring-edge shadow-[0_24px_60px_-12px_light-dark(rgba(0,0,0,0.3),rgba(0,0,0,0.9))] -rotate-2 hover:rotate-0 transition-transform duration-300"
      >
        <img
          src={StashixWeb.CoverUrl.put_query(@hero.cover, s: "l")}
          alt=""
          class="w-full h-full object-cover"
          onerror="this.style.display='none'"
          draggable="false"
        />
      </.link>

      <div class="relative min-w-0 flex-1 text-center sm:text-left sm:pb-1">
        <div class="rise flex items-center justify-center sm:justify-start flex-wrap gap-x-3 gap-y-2 mb-3" style="--i:1">
          <.sticker :if={@hero.sticker} size="lg">{@hero.sticker}</.sticker>
          <.eyebrow>
            {@hero.eyebrow}
            <span :if={@hero.series} class="text-fg/25"> / </span>
            <.link
              :if={@hero.series}
              navigate={~p"/series/#{slug_param(@hero.series)}"}
              class="hover:text-fg transition-colors"
            >
              {@hero.series.name}
            </.link>
          </.eyebrow>
        </div>

        <.display_heading level={1} size="hero" class="rise" style="--i:2">{@hero.title}</.display_heading>

        <p
          :if={@hero.meta != []}
          class="rise flex items-center justify-center sm:justify-start flex-wrap gap-x-3 gap-y-1 mt-4 text-sm text-fg-soft tabular-nums"
          style="--i:3"
        >
          <span :for={part <- @hero.meta}>{part}</span>
        </p>
        <.progress_bar
          :if={@hero.progress}
          value={@hero.progress}
          label={gettext("Reading progress")}
          class="rise h-1.5 mt-3 mx-auto sm:mx-0 max-w-xs"
          style="--i:3"
        />

        <div class="rise flex items-center justify-center sm:justify-start flex-wrap gap-4 mt-7" style="--i:4">
          <% {label, icon, to} = @hero.primary %>
          <.ink_button navigate={to}><.icon name={icon} class="w-4 h-4" /> {label}</.ink_button>
          <.ink_button :if={@hero.secondary} variant="ghost" navigate={elem(@hero.secondary, 1)}>
            {elem(@hero.secondary, 0)}
          </.ink_button>
        </div>
      </div>
    </header>
    """
  end

  # Same footprint as home_hero/1, shown for the static render while the
  # spotlight has not been picked yet, so nothing jumps when it arrives.
  defp home_hero_placeholder(assigns) do
    ~H"""
    <div
      class="relative flex flex-col items-center sm:flex-row sm:items-end gap-7 sm:gap-12 pt-2"
      aria-hidden="true"
    >
      <div class="w-36 sm:w-44 flex-shrink-0 aspect-[2/3] rounded-md bg-fg/[0.06] ring-1 ring-edge -rotate-2 animate-pulse">
      </div>
      <div class="flex-1 w-full sm:pb-1 space-y-4">
        <div class="h-3 w-32 mx-auto sm:mx-0 rounded-sm bg-fg/[0.06]"></div>
        <div class="h-12 md:h-16 w-3/4 max-w-md mx-auto sm:mx-0 rounded-sm bg-fg/[0.06] animate-pulse"></div>
        <div class="h-4 w-40 mx-auto sm:mx-0 rounded-sm bg-fg/[0.06]"></div>
        <div class="h-12 w-44 mx-auto sm:mx-0 mt-7 rounded-md bg-fg/[0.06]"></div>
      </div>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    picks? =
      (assigns.next_issue == [] or length(assigns.continue_reading) <= 1) and
        (assigns.recommendations.books != [] or assigns.recommendations.series != [])

    # The hero already shows the first book in progress
    also_reading = Enum.drop(assigns.continue_reading, 1)

    pair_queues? =
      also_reading != [] and assigns.next_issue != [] and
        length(also_reading) <= 2 and length(assigns.next_issue) <= 2

    # Empty libraries stay off the home page, unless a scan is filling one
    shown_libraries =
      Enum.filter(assigns.libraries_data, fn data ->
        data.book_count + data.issue_count > 0 or Map.has_key?(assigns.scan_progress, data.library.id)
      end)

    assigns =
      assign(assigns,
        hero: hero(assigns),
        shown_libraries: shown_libraries,
        also_reading: also_reading,
        pair_queues?: pair_queues?,
        # Several libraries make a tall side column until it turns two-wide
        # at 2xl, so short queues stack until then to fill the space beside it.
        # A queue of one book takes the whole width instead.
        queue_cols:
          cond do
            not pair_queues? -> "grid-cols-1 sm:grid-cols-2"
            length(shown_libraries) > 1 -> "grid-cols-1 sm:grid-cols-2 2xl:grid-cols-1"
            true -> "grid-cols-1 sm:grid-cols-2 lg:grid-cols-1"
          end,
        library_options: for(%{library: lib} <- assigns.libraries_data, do: {lib.name, lib.id}),
        recent_library_name:
          Enum.find_value(assigns.libraries_data, fn %{library: lib} ->
            lib.id == assigns.recent_library && lib.name
          end),
        picks?: picks?,
        libraries_pair?: length(shown_libraries) > 1,
        queues?: picks? or length(assigns.continue_reading) > 1 or assigns.next_issue != []
      )

    ~H"""
    <.page wide cover_src={@hero && StashixWeb.CoverUrl.put_query(@hero.cover, s: "s")}>
      <.home_hero :if={@hero} hero={@hero} />
      <.home_hero_placeholder :if={!@hero and @picks_pending} />

      <.page_hero :if={!@hero and !@picks_pending} title={gettext("Your stash")} eyebrow={gettext("Welcome")} />
      <.empty_state :if={!@hero and !@picks_pending} ghost="0" title={gettext("Nothing on the shelves yet")}>
        {gettext("Add a library and scan it, and what you can read shows up here.")}
        <:actions :if={@current_user.role == :admin}>
          <.ink_button navigate={~p"/admin/libraries"}><.icon name="lucide-folder-plus" class="w-4 h-4" /> {gettext(
            "Add a library"
          )}</.ink_button>
        </:actions>
      </.empty_state>

      <.panel :if={@hero || @picks_pending} variant="indicia">
        <.stat_list inline class="px-6 py-5 lg:py-3.5">
          <.stat label={gettext("Series")} navigate={~p"/series"}>{@total_series}</.stat>
          <.stat label={gettext("Books")} navigate={~p"/books"}>{@total_books}</.stat>
          <.stat label={gettext("Issues")} navigate={~p"/issues"}>{@total_issues}</.stat>
        </.stat_list>
      </.panel>

      <%!-- Below lg the queue row dissolves into this column so the libraries
           can move to the very end, after the recent shelves. --%>
      <div class="flex flex-col gap-8 lg:block lg:space-y-8">
        <%!-- Reading queues on the left, libraries down the side --%>
        <div class="contents lg:flex lg:flex-row lg:items-start lg:gap-10">
          <div :if={@queues?} class="flex-1 min-w-0 space-y-8">
            <%!-- Short queues share a row on desktop instead of each leaving half a row empty --%>
            <div
              :if={@also_reading != [] or @next_issue != []}
              class={
                cond do
                  not @pair_queues? -> "space-y-8"
                  @libraries_pair? -> "grid grid-cols-1 2xl:grid-cols-2 gap-8"
                  true -> "grid grid-cols-1 lg:grid-cols-2 gap-8"
                end
              }
            >
              <.section :if={@also_reading != []} title={gettext("Also reading")} count={length(@also_reading)}>
                <div class={["grid gap-2.5", length(@also_reading) > 1 && @queue_cols]}>
                  <.book_row :for={%{book: book, progression: read} <- @also_reading} book={book} read={read} />
                </div>
              </.section>

              <.section :if={@next_issue != []} title={gettext("Up next")} count={length(@next_issue)}>
                <:actions :if={length(@next_issue) > 6}>
                  <.text_link navigate={~p"/issues"}>
                    {gettext("See all")} <.icon name="lucide-arrow-right" class="w-4 h-4 text-ink" />
                  </.text_link>
                </:actions>
                <div class={["grid gap-2.5", length(@next_issue) > 1 && @queue_cols]}>
                  <.book_row :for={book <- Enum.take(@next_issue, 6)} book={book} />
                </div>
              </.section>
            </div>

            <.section :if={@picks?} title={gettext("Start reading")}>
              <div class="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                <.book_row :for={book <- @recommendations.books} book={book} />
                <.media_row
                  :for={s <- @recommendations.series}
                  navigate={~p"/series/#{slug_param(s)}"}
                  title={s.name}
                  cover_url={StashixWeb.CoverUrl.series(s)}
                  blurhash={s.cover_blurhash}
                  library_kind={Stashix.Library.cached_library_kind(s.library_id)}
                  eyebrow={gettext("Series")}
                  detail={
                    [
                      s.issue_count && series_count_label(s.issue_count, @books_mode),
                      Stashix.Formatters.series_years(s)
                    ]
                    |> Enum.filter(& &1)
                    |> Enum.join(" · ")
                  }
                />
              </div>
            </.section>
          </div>

          <.section
            :if={@shown_libraries != []}
            title={gettext("Libraries")}
            count={length(@shown_libraries)}
            class={[
              "w-full order-last lg:order-none",
              @queues? && "lg:w-64 lg:flex-shrink-0",
              @queues? && @libraries_pair? && "2xl:w-[33rem]"
            ]}
          >
            <%!-- Two columns on wide screens so a long library list doesn't trail far below the queues --%>
            <div class={[
              "grid gap-4",
              if(@queues?,
                do: ["grid-cols-1 sm:grid-cols-2 lg:grid-cols-1", @libraries_pair? && "2xl:grid-cols-2"],
                else: "grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 2xl:grid-cols-4"
              )
            ]}>
              <%!-- Two across in the side column: an odd last card takes the right-hand slot, against the page edge --%>
              <.collection_card
                :for={{data, i} <- Enum.with_index(@shown_libraries, 1)}
                class={
                  @queues? && @libraries_pair? && i == length(@shown_libraries) && rem(i, 2) == 1 &&
                    "2xl:col-start-2"
                }
                spine={@queues?}
                navigate={~p"/library/#{slug_param(data.library)}"}
                name={data.library.name}
                library_kind={data.library.kind}
                covers={for book <- Enum.take(data.cover_books, 5), do: ~p"/api/books/#{book.id}/cover?s=sx"}
                stats={count_stats(data.series_count, data.book_count, data.issue_count)}
              >
                <:menu :if={@current_user.role == :admin}>
                  <.library_menu id={"home-lib-menu-#{data.library.id}"} library_id={data.library.id} />
                </:menu>
                <.pill :if={data.total_size > 0} tag="span" static>
                  {Format.bytes(data.total_size)}
                </.pill>
                <.scan_status
                  :if={@scan_progress[data.library.id]}
                  progress={@scan_progress[data.library.id]}
                  name={data.library.name}
                />
              </.collection_card>
            </div>
          </.section>
        </div>

        <.shelf :if={@home_collections != []} id="home-collections" title={gettext("Your collections")}>
          <:actions>
            <.view_all to={~p"/collections"} />
          </:actions>
          <div :for={item <- @home_collections} id={"home-collection-#{item.collection.id}"} class="flex-shrink-0 w-64">
            <.collection_card
              navigate={~p"/collection/#{item.collection.id}"}
              name={item.collection.name}
              icon="lucide-gallery-vertical-end"
              covers={for id <- item.cover_ids, do: ~p"/api/books/#{id}/cover?s=sx"}
              stats={[{ngettext("book", "books", item.count), item.count}]}
              note={gettext("Empty")}
            />
          </div>
        </.shelf>

        <%!-- One library picker for all the recent shelves --%>
        <.recent_filter
          :if={@recent_series != [] or @recent_books != [] or @recent_issues != [] or @recent_library}
          value={@recent_library}
          options={@library_options}
        />

        <.shelf :if={@recent_series != [] or @recent_library} id="home-recent-series" title={gettext("Recent series")}>
          <:actions>
            <.view_all to={~p"/series"} />
          </:actions>
          <.series_card
            :for={s <- @recent_series}
            series={s}
            novels={@books_mode}
            scope="recent-series"
            class="flex-shrink-0 w-36"
          />
          <.recent_empty :if={@recent_series == []} kind="series" library={@recent_library_name} />
        </.shelf>

        <.shelf :if={@recent_books != [] or @recent_library} id="home-recent-books" title={gettext("Recent books")}>
          <:actions>
            <.view_all to={~p"/books"} />
          </:actions>
          <.book_card
            :for={book <- @recent_books}
            book={book}
            read={@progress_map[book.id]}
            as={if @books_mode, do: :novel, else: :book}
            scope="recent-books"
            class="flex-shrink-0 w-36"
          />
          <.recent_empty :if={@recent_books == []} kind="books" library={@recent_library_name} />
        </.shelf>

        <.shelf
          :if={!@books_mode and (@recent_issues != [] or @recent_library)}
          id="home-recent-issues"
          title={gettext("Recent issues")}
        >
          <:actions>
            <.view_all to={~p"/issues"} />
          </:actions>
          <.book_card
            :for={book <- @recent_issues}
            book={book}
            read={@progress_map[book.id]}
            as={:issue}
            scope="recent-issues"
            class="flex-shrink-0 w-36"
          />
          <.recent_empty :if={@recent_issues == []} kind="issues" library={@recent_library_name} />
        </.shelf>
      </div>
    </.page>
    """
  end

  # Stands in for a recent shelf's row when the picked library has none.
  attr :kind, :string, required: true
  attr :library, :string, default: nil

  defp recent_empty(assigns) do
    ~H"""
    <.empty_state ghost="0" title={gettext("Nothing here yet")} class="w-full flex-shrink-0 py-4 sm:py-6">
      {recent_empty_text(@kind, @library || gettext("this library"))}
    </.empty_state>
    """
  end

  defp recent_empty_text("series", library),
    do: gettext("No series in %{library} yet. Pick another library above.", library: library)

  defp recent_empty_text("books", library),
    do: gettext("No books in %{library} yet. Pick another library above.", library: library)

  defp recent_empty_text("issues", library),
    do: gettext("No issues in %{library} yet. Pick another library above.", library: library)

  # Library picker for the recent shelves; only worth showing with more than
  # one library.
  attr :value, :any, default: nil
  attr :options, :list, required: true

  defp recent_filter(assigns) do
    ~H"""
    <form
      :if={length(@options) > 1}
      id="home-recent-filter"
      phx-change="filter_recent"
      class="flex items-center justify-end gap-3"
    >
      <span class="text-xs font-medium uppercase tracking-widest text-muted">{gettext("Recently added from")}</span>
      <.ink_select
        id="home-recent-library"
        name="value"
        label={gettext("Library")}
        size="sm"
        prompt={gettext("All libraries")}
        value={@value}
        options={@options}
      />
    </form>
    """
  end

  attr :progress, :map, required: true
  attr :name, :string, required: true

  # Scan progress inside a library card; fades out once the scan is done.
  defp scan_status(assigns) do
    progress = assigns.progress
    failed = Map.get(progress, :failed, false)
    collecting = progress.total == 0 and not progress.done and not failed

    assigns =
      assign(assigns,
        failed: failed,
        collecting: collecting,
        label:
          cond do
            failed -> gettext("Scan failed")
            progress.done -> gettext("Complete")
            collecting -> gettext("Collecting files…")
            true -> gettext("Scanning… %{done}/%{total}", done: progress.scanned, total: progress.total)
          end,
        value:
          cond do
            failed -> 1.0
            progress.done -> 1.0
            collecting -> nil
            true -> progress.scanned / progress.total
          end
      )

    ~H"""
    <div class={["mt-2.5 transition-opacity duration-1000", if(@progress.done, do: "opacity-0", else: "opacity-100")]}>
      <p class={[
        "mb-1 text-[10px] font-bold tracking-[0.14em] uppercase tabular-nums",
        if(@failed, do: "text-danger", else: "text-ink/80")
      ]}>
        {@label}
      </p>
      <p :if={@failed && @progress[:error]} class="mt-0.5 text-[10px] text-danger leading-tight break-words">
        {@progress[:error]}
      </p>
      <.run_bar :if={not @failed} value={@value} label={gettext("%{library} scan progress", library: @name)} />
    </div>
    """
  end
end
