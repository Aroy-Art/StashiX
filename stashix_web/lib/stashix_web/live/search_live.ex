# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.SearchLive do
  use StashixWeb, :live_view

  alias Stashix.{Formatters, Library}
  alias Stashix.Accounts.User
  alias Stashix.Library.{Book, BookCredit}

  on_mount {StashixWeb.Live.Hooks, :require_auth}

  @page_size 48
  # Per-section sample on the All tab; the grid shows 12/15/18/16 of these
  # depending on its column count (see preview_class/1).
  @preview 18

  @type_values ~w(all issue standalone series)

  @age_ratings Ecto.Enum.values(Book, :age_rating)
  @age_rating_strings Enum.map(@age_ratings, &to_string/1)
  @credit_roles BookCredit |> Ecto.Enum.values(:role) |> Enum.map(&to_string/1)

  # URL params that count as filters (everything except q, type, sort, page).
  @filter_keys ~w(from to age format creator creator_match role library publisher genre tag character team location status series_status)
  # Name-based book facets, each with a typeahead picker; facets/0 has their labels.
  @facet_keys ~w(genre tag character team location)
  @max_facet_names 10
  @max_creators 10

  @impl true
  def mount(_params, _session, socket) do
    year_counts = Library.book_year_counts(socket.assigns.browse_access)

    {:ok,
     assign(socket,
       page_title: gettext("Search"),
       params: %{},
       page: 1,
       books: [],
       books_total: 0,
       standalone_books: [],
       standalone_books_total: 0,
       series: [],
       series_total: 0,
       collections: [],
       type_counts: %{},
       total_pages: 1,
       progress_map: %{},
       publishers: Library.list_publishers_with_books(socket.assigns.browse_access),
       facets: facets(),
       # Facets nothing in the library uses stay out of the sidebar.
       facets_present: Enum.filter(@facet_keys, &Library.facet_any?(String.to_existing_atom(&1))),
       facet_query: {nil, ""},
       facet_suggestions: [],
       year_counts: year_counts,
       years: Enum.map(year_counts, &elem(&1, 0)),
       # File formats are extended book info; without it there's no format filter.
       formats:
         if(User.ui_setting(socket.assigns.current_user, "extended_book_info") == "on",
           do: Enum.map(Library.book_formats_present(socket.assigns.browse_access), &to_string/1),
           else: []
         ),
       types: types(),
       read_statuses: read_statuses(),
       series_statuses: series_statuses(),
       age_ratings: @age_ratings,
       credit_roles: @credit_roles,
       creator_query: "",
       creator_suggestions: [],
       selected_creators: [],
       navbar_sync_query: "",
       loading: true
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    params = normalize_params(params, socket.assigns)
    page = parse_int(params["page"]) || 1

    {:noreply,
     socket
     |> assign(params: params, page: max(page, 1), navbar_sync_query: params["q"])
     |> assign_selected_creators()
     |> load_results()}
  end

  defp assign_selected_creators(socket) do
    ids = socket.assigns.params["creator"]

    if Enum.map(socket.assigns.selected_creators, & &1.id) == ids,
      do: socket,
      else: assign(socket, selected_creators: Library.get_creators(ids))
  end

  @impl true
  # Typing in the creator box only refreshes suggestions; picking one filters.
  def handle_event("filter", %{"_target" => ["creator_search"]} = form, socket) do
    query = form["creator_search"] || ""

    {:noreply,
     assign(socket,
       creator_query: query,
       creator_suggestions:
         Library.search_creators(query,
           exclude: socket.assigns.params["creator"],
           access: socket.assigns.browse_access
         )
     )}
  end

  # Same for the genre/tag/character/team/location boxes.
  def handle_event("filter", %{"_target" => [target]} = form, socket)
      when target in ~w(genre_search tag_search character_search team_search location_search) do
    key = String.replace_suffix(target, "_search", "")
    query = form[target] || ""

    {:noreply,
     assign(socket,
       facet_query: {key, query},
       facet_suggestions:
         Library.search_facet_names(String.to_existing_atom(key), query,
           exclude: socket.assigns.params[key],
           access: socket.assigns.browse_access
         )
     )}
  end

  def handle_event("filter", form, socket) do
    params =
      socket.assigns.params
      |> Map.take(["type", "sort"])
      |> Map.merge(Map.take(form, ["q" | @filter_keys]))

    {:noreply, patch(socket, params, replace: true)}
  end

  # The navbar search box mirrors this page's query (see navbar_sync_query).
  def handle_event("navbar_search", %{"value" => q}, socket), do: {:noreply, set_query(socket, q)}
  def handle_event("navbar_submit", %{"q" => q}, socket), do: {:noreply, set_query(socket, q)}
  def handle_event("clear_query", _params, socket), do: {:noreply, set_query(socket, "")}

  # From the YearRange slider hook; nil means "no bound".
  def handle_event("set_years", %{"from" => from, "to" => to}, socket) do
    params = Map.merge(socket.assigns.params, %{"from" => from, "to" => to})
    {:noreply, patch(socket, params, replace: true)}
  end

  def handle_event("select_creator", %{"id" => id}, socket) do
    ids = socket.assigns.params["creator"] ++ [id]

    {:noreply,
     socket
     |> assign(creator_query: "", creator_suggestions: [])
     |> patch(Map.put(socket.assigns.params, "creator", ids))}
  end

  def handle_event("select_facet", %{"facet" => key, "name" => name}, socket) when key in @facet_keys do
    {:noreply,
     socket
     |> assign(facet_query: {nil, ""}, facet_suggestions: [])
     |> patch(Map.put(socket.assigns.params, key, socket.assigns.params[key] ++ [name]))}
  end

  # Pushed by the combobox hook, which all the pickers share.
  def handle_event("close_creator_suggestions", _params, socket) do
    {:noreply,
     assign(socket, creator_query: "", creator_suggestions: [], facet_query: {nil, ""}, facet_suggestions: [])}
  end

  def handle_event("set_type", %{"type" => type}, socket) do
    {:noreply, patch(socket, Map.put(socket.assigns.params, "type", type))}
  end

  def handle_event("sort", %{"value" => sort}, socket) do
    {:noreply, patch(socket, Map.put(socket.assigns.params, "sort", sort))}
  end

  def handle_event("remove_filter", %{"key" => key, "value" => value}, socket)
      when key in ["age", "format", "creator" | @facet_keys] do
    values = List.delete(socket.assigns.params[key] || [], value)
    {:noreply, patch(socket, Map.put(socket.assigns.params, key, values))}
  end

  def handle_event("remove_filter", %{"key" => "year"}, socket) do
    {:noreply, patch(socket, Map.drop(socket.assigns.params, ["from", "to"]))}
  end

  def handle_event("remove_filter", %{"key" => key}, socket) do
    {:noreply, patch(socket, Map.delete(socket.assigns.params, key))}
  end

  def handle_event("clear_filters", _params, socket) do
    {:noreply, patch(socket, Map.drop(socket.assigns.params, @filter_keys))}
  end

  def handle_event("goto_page", %{"page" => p}, socket) do
    page = String.to_integer(p) |> max(1) |> min(socket.assigns.total_pages)
    {:noreply, push_patch(socket, to: search_path(socket.assigns.params, page))}
  end

  @impl true
  def handle_info({:scan_progress, _}, socket), do: {:noreply, socket}
  def handle_info({:book_added, _}, socket), do: {:noreply, socket}
  def handle_info({:cover_updated, _}, socket), do: {:noreply, socket}

  defp set_query(socket, q) do
    if String.trim(q) == socket.assigns.params["q"],
      do: socket,
      else: patch(socket, Map.put(socket.assigns.params, "q", q), replace: true)
  end

  # Any filter change resets pagination.
  defp patch(socket, params, opts \\ []) do
    push_patch(socket,
      to: search_path(normalize_params(params, socket.assigns), 1),
      replace: opts[:replace] || false
    )
  end

  defp search_path(params, page) do
    query =
      params
      |> Map.reject(fn {_k, v} -> v in [nil, "", []] end)
      |> Map.reject(fn {k, v} -> {k, v} in [{"type", "all"}, {"sort", default_sort(params)}] end)
      |> then(&if(page > 1, do: Map.put(&1, "page", page), else: &1))

    ~p"/search?#{query}"
  end

  # Keep only known, well-formed params so the URL is the single source of truth.
  # from/to must be release years present in the library (`years`), and
  # format one of the file formats on offer (`formats`).
  defp normalize_params(params, %{years: years, formats: formats}) do
    q = params |> Map.get("q", "") |> to_string() |> String.trim()

    type = if params["type"] in @type_values, do: params["type"], else: "all"

    sort_values = Enum.map(search_sort_options(), &elem(&1, 1))
    sort = if params["sort"] in sort_values, do: params["sort"], else: nil
    # Relevance only means something with a query.
    sort = if sort == "relevance" and q == "", do: nil, else: sort

    age =
      params
      |> Map.get("age", [])
      |> List.wrap()
      |> Enum.filter(&(&1 in @age_rating_strings))
      |> Enum.uniq()

    format =
      params
      |> Map.get("format", [])
      |> List.wrap()
      |> Enum.filter(&(&1 in formats))
      |> Enum.uniq()

    {year_from, year_to} = normalize_year_range(params["from"], params["to"], years)

    creators =
      params
      |> Map.get("creator", [])
      |> List.wrap()
      |> Enum.map(&cast_uuid/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.take(@max_creators)

    status = if params["status"] in ["unread", "in_progress", "read"], do: params["status"]

    series_status =
      if params["series_status"] in ["ongoing", "completed"], do: params["series_status"]

    %{
      "q" => q,
      "type" => type,
      "sort" => sort,
      "from" => year_from,
      "to" => year_to,
      "age" => age,
      "format" => format,
      "library" => blank_to_nil(params["library"]),
      "publisher" => blank_to_nil(params["publisher"]),
      "creator" => creators,
      "creator_match" => if(length(creators) > 1 and params["creator_match"] == "any", do: "any"),
      "role" => if(params["role"] in @credit_roles, do: params["role"]),
      "status" => status,
      "series_status" => series_status,
      "page" => params["page"]
    }
    |> Map.merge(Map.new(@facet_keys, &{&1, normalize_names(params[&1])}))
    |> then(&Map.put(&1, "sort", &1["sort"] || default_sort(&1)))
  end

  # Drop years not in the library; a bound at the library's edge is no bound.
  defp normalize_year_range(_from, _to, []), do: {nil, nil}

  defp normalize_year_range(from, to, years) do
    {first, last} = {List.first(years), List.last(years)}
    valid = fn v -> (y = parse_int(v)) in years && y end
    {from, to} = {valid.(from), valid.(to)}
    {from, to} = if from && to && from > to, do: {to, from}, else: {from, to}

    {
      if(from && from != first, do: to_string(from)),
      if(to && to != last, do: to_string(to))
    }
  end

  defp default_sort(%{"q" => q}) when is_binary(q) and q != "", do: "relevance"
  defp default_sort(_), do: "title_asc"

  defp load_results(socket) do
    %{params: params, page: page} = socket.assigns
    user_id = socket.assigns.current_user.id
    filters = build_filters(params, user_id)
    offset = (page - 1) * @page_size
    access = socket.assigns.browse_access

    {books, books_total} =
      case params["type"] do
        "series" ->
          {[], 0}

        "all" ->
          Library.search_filtered_books(Map.put(filters, :types, ["issue"]), limit: @preview, access: access)

        type ->
          Library.search_filtered_books(Map.put(filters, :types, [type]),
            limit: @page_size,
            offset: offset,
            access: access
          )
      end

    {standalone_books, standalone_books_total} =
      if params["type"] == "all" do
        Library.search_filtered_books(Map.put(filters, :types, ["standalone"]), limit: @preview, access: access)
      else
        {[], 0}
      end

    # Read status is per-book, so it can't meaningfully narrow series.
    {series, series_total} =
      cond do
        params["status"] ->
          {[], 0}

        params["type"] == "series" ->
          Library.search_filtered_series(filters, limit: @page_size, offset: offset, access: access)

        params["type"] == "all" ->
          Library.search_filtered_series(filters, limit: @preview, access: access)

        true ->
          {[], 0}
      end

    # The All tab only samples each section; paging lives on the type tabs.
    paged_total =
      case params["type"] do
        "all" -> 0
        "series" -> series_total
        _ -> books_total
      end

    # Every type tab shows its count; reuse the totals loaded above.
    loaded =
      case params["type"] do
        "all" -> %{"issue" => books_total, "standalone" => standalone_books_total, "series" => series_total}
        "series" -> %{"series" => series_total}
        type -> %{type => books_total}
      end

    type_counts =
      Map.new(["issue", "standalone", "series"], fn type ->
        {type, Map.get_lazy(loaded, type, fn -> count_type(type, filters, params, access) end)}
      end)

    assign(socket,
      type_counts: Map.put(type_counts, "all", Enum.sum(Map.values(type_counts))),
      books: books,
      books_total: books_total,
      standalone_books: standalone_books,
      standalone_books_total: standalone_books_total,
      series: series,
      series_total: series_total,
      # Collections match by name only, on the All tab; they aren't narrowed
      # by the Comics / Books switcher (they're the user's own mix).
      collections:
        if(params["type"] == "all" and is_binary(params["q"]),
          do: Stashix.Collections.search(socket.assigns.current_user, socket.assigns.access, params["q"]),
          else: []
        ),
      total_pages: max(1, ceil(paged_total / @page_size)),
      progress_map: Library.progress_map(user_id, Enum.map(books ++ standalone_books, & &1.id)),
      loading: false
    )
  end

  # Read status is per-book, so series never match a status filter.
  defp count_type("series", _filters, %{"status" => status}, _access) when not is_nil(status), do: 0
  defp count_type("series", filters, _params, access), do: Library.count_filtered_series(filters, access: access)

  defp count_type(type, filters, _params, access),
    do: Library.count_filtered_books(Map.put(filters, :types, [type]), access: access)

  defp build_filters(params, user_id) do
    %{
      q: if(String.length(params["q"]) >= 2, do: params["q"]),
      year_from: parse_int(params["from"]),
      year_to: parse_int(params["to"]),
      age_ratings: Enum.map(params["age"], &String.to_existing_atom/1),
      formats: Enum.map(params["format"], &String.to_existing_atom/1),
      library_id: params["library"],
      publisher_id: params["publisher"],
      creator_ids: params["creator"],
      creator_match: params["creator_match"] || "all",
      role: params["role"],
      read_status: params["status"],
      series_status: params["series_status"],
      user_id: user_id,
      sort: params["sort"]
    }
    |> Map.merge(Map.new(@facet_keys, &{String.to_existing_atom(&1), params[&1]}))
  end

  defp parse_int(nil), do: nil
  defp parse_int(v) when is_integer(v), do: v

  defp parse_int(v) when is_binary(v) do
    case Integer.parse(String.trim(v)) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_int(_), do: nil

  defp cast_uuid(v) do
    case Ecto.UUID.cast(v || "") do
      {:ok, id} -> id
      :error -> nil
    end
  end

  defp blank_to_nil(v) when is_binary(v) do
    case String.trim(v) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_), do: nil

  # Chips for the active-filter bar: {label, key, value}
  defp active_filters(params, assigns) do
    year =
      case {params["from"], params["to"]} do
        {nil, nil} -> []
        {f, nil} -> [{gettext("Released %{year}+", year: f), "year", nil}]
        {nil, t} -> [{gettext("Released ≤ %{year}", year: t), "year", nil}]
        {y, y} -> [{gettext("Released %{year}", year: y), "year", nil}]
        {f, t} -> [{gettext("Released %{from}–%{to}", from: f, to: t), "year", nil}]
      end

    ages = for a <- params["age"], do: {short_age_label(a), "age", a}
    formats = for f <- params["format"], do: {String.upcase(f), "format", f}

    library =
      if id = params["library"] do
        name = Enum.find_value(assigns.sidebar_libraries, gettext("Library"), &(&1.id == id && &1.name))
        [{name, "library", nil}]
      else
        []
      end

    publisher =
      if id = params["publisher"] do
        name = Enum.find_value(assigns.publishers, gettext("Publisher"), &(&1.id == id && &1.name))
        [{name, "publisher", nil}]
      else
        []
      end

    creator =
      assigns.selected_creators
      |> Enum.with_index()
      |> Enum.map(fn {c, i} ->
        label =
          cond do
            i == 0 -> gettext("Creator: %{name}", name: c.name)
            params["creator_match"] == "any" -> gettext("or %{name}", name: c.name)
            true -> gettext("and %{name}", name: c.name)
          end

        {label, "creator", c.id}
      end)

    role = if r = params["role"], do: [{gettext("Role: %{role}", role: r), "role", nil}], else: []

    status =
      if s = params["status"] do
        [{List.keyfind(read_statuses(), s, 1) |> elem(0), "status", nil}]
      else
        []
      end

    series_status =
      if s = params["series_status"] do
        [{List.keyfind(series_statuses(), s, 1) |> elem(0), "series_status", nil}]
      else
        []
      end

    facets =
      for {key, title, _, _} <- facets(),
          name <- params[key],
          do: {gettext("%{facet}: %{name}", facet: title, name: name), key, name}

    year ++ ages ++ formats ++ creator ++ role ++ library ++ publisher ++ facets ++ status ++ series_status
  end

  # A facet param is a name or a list of names (chips on book pages link with one).
  defp normalize_names(value) do
    value
    |> List.wrap()
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(@max_facet_names)
  end

  defp types do
    [
      {gettext("All"), "all"},
      {gettext("Issues"), "issue"},
      {gettext("Books"), "standalone"},
      {gettext("Series"), "series"}
    ]
  end

  defp read_statuses do
    [
      {gettext("Any"), ""},
      {gettext("Unread"), "unread"},
      {gettext("In progress"), "in_progress"},
      {gettext("Read"), "read"}
    ]
  end

  defp series_statuses do
    [{gettext("Any"), ""}, {gettext("Ongoing"), "ongoing"}, {gettext("Completed"), "completed"}]
  end

  defp search_sort_options, do: [{gettext("Relevance"), "relevance"} | sort_options(:titles)]

  # {param, title, search placeholder, nothing-found text}
  defp facets do
    [
      {"genre", gettext("Genre"), gettext("Search genres..."), gettext("No genres found")},
      {"tag", gettext("Tag"), gettext("Search tags..."), gettext("No tags found")},
      {"character", gettext("Character"), gettext("Search characters..."), gettext("No characters found")},
      {"team", gettext("Team"), gettext("Search teams..."), gettext("No teams found")},
      {"location", gettext("Location"), gettext("Search locations..."), gettext("No locations found")}
    ]
  end

  defp short_age_label("unknown"), do: gettext("Unrated")
  defp short_age_label("everyone"), do: gettext("Everyone")
  defp short_age_label("teen"), do: gettext("Teen")
  defp short_age_label("teen_plus"), do: gettext("Teen+")
  defp short_age_label("mature"), do: gettext("Mature")
  defp short_age_label("adult"), do: gettext("Adult")
  defp short_age_label("explicit"), do: gettext("Explicit")
  defp short_age_label(other), do: other

  defp filter_count(params) do
    Enum.count(@filter_keys, fn
      k when k in ["age", "format", "creator" | @facet_keys] -> params[k] != []
      "creator_match" -> false
      k -> params[k] != nil
    end)
  end

  defp result_count(assigns) do
    case assigns.params["type"] do
      "series" -> assigns.series_total
      "all" -> assigns.books_total + assigns.standalone_books_total + assigns.series_total + length(assigns.collections)
      _ -> assigns.books_total
    end
  end

  # Cover of the top hit, washed across the hero like on the detail pages.
  defp backdrop_cover(%{series: [s | _]}), do: ~p"/api/series/#{s.id}/cover?s=s"

  defp backdrop_cover(assigns) do
    case Enum.find(assigns.standalone_books ++ assigns.books, & &1.cover) do
      nil -> nil
      book -> ~p"/api/books/#{book.id}/cover?s=s"
    end
  end

  defp book_title(%{type: "issue", issue_number: n} = book) when not is_nil(n),
    do: "##{n} – #{book.title}"

  defp book_title(book), do: book.title

  defp book_progress(progress_map, book), do: progress_map[book.id]

  defp book_subtitle(%{type: "issue", series: %{name: name}}), do: name
  defp book_subtitle(book), do: book.year && to_string(book.year)

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        active: active_filters(assigns.params, assigns),
        filter_count: filter_count(assigns.params),
        sort_options: search_sort_options(),
        count: result_count(assigns),
        backdrop: backdrop_cover(assigns),
        show_series: assigns.series != [] and assigns.params["type"] in ["all", "series"],
        show_standalone_books: assigns.standalone_books != [] and assigns.params["type"] == "all",
        show_books: assigns.books != []
      )

    ~H"""
    <.page wide fade cover_src={@backdrop}>
      <div class="flex flex-col gap-6 lg:grid lg:grid-cols-[minmax(0,1fr)_17rem] lg:grid-rows-[auto_auto_1fr] lg:gap-x-10 lg:gap-y-7">
        <form id="search-form" phx-change="filter" phx-submit="filter" class="contents">
          <%!-- Hero: the query is the headline, the result count looms behind it --%>
          <header class="relative lg:col-span-2 pt-2">
            <%!-- The query input is the visual headline; this names the page for screen readers --%>
            <h1 class="sr-only">{gettext("Search")}</h1>
            <.ghost_numeral :if={@count > 0} class="hidden lg:block absolute top-1 right-0 text-[7rem] xl:text-[8rem]">
              {@count}
            </.ghost_numeral>

            <div class="rise relative flex items-center gap-3 mb-2" style="--i:1">
              <.eyebrow>{gettext("Search the stash")}</.eyebrow>
              <span class="hidden sm:block"><.kbd keys={["Ctrl", "K"]} /></span>
            </div>

            <div class="rise relative" style="--i:2">
              <.icon
                name="lucide-search"
                class="w-7 h-7 sm:w-9 sm:h-9 md:w-10 md:h-10 absolute left-0 top-1/2 -translate-y-1/2 text-ink pointer-events-none"
              />
              <input
                id="search-q"
                type="search"
                name="q"
                value={@params["q"]}
                data-ctrl-k-target
                phx-debounce="300"
                placeholder={gettext("Title, creator or ISBN")}
                aria-label={gettext("Search")}
                autocomplete="off"
                class="search-headline w-full pt-1 pb-2 pl-10 sm:pl-12 md:pl-14 pr-12 sm:pr-14 text-4xl sm:text-5xl md:text-6xl text-fg"
                autofocus
              />
              <button
                :if={@params["q"] != ""}
                type="button"
                phx-click={JS.push("clear_query") |> JS.dispatch("stashix:clear-input", to: "#search-q")}
                aria-label={gettext("Clear search")}
                class="absolute right-0 top-1/2 -translate-y-1/2 flex items-center justify-center w-9 h-9 sm:w-10 sm:h-10 rounded-full bg-raised hover:bg-ink text-fg-soft hover:text-gray-950 transition-colors"
              >
                <.icon name="lucide-x" class="w-5 h-5" />
              </button>
            </div>

            <p
              class="rise relative flex items-center flex-wrap gap-x-3 gap-y-1 mt-4 text-sm text-fg-soft tabular-nums"
              style="--i:3"
            >
              <span>
                <span class="text-fg font-semibold">{Format.integer(@count)}</span>
                {ngettext("result", "results", @count)}
              </span>
            </p>
          </header>

          <%!-- Filters: rail on lg+, slide-over drawer below --%>
          <aside
            id="search-filters"
            aria-label={gettext("Filters")}
            class="filter-drawer lg:col-start-2 lg:row-start-2 lg:row-span-2 lg:self-start"
          >
            <.panel
              variant="rail"
              class="min-h-full lg:min-h-0 lg:rounded-lg"
              inner_class="lg:rounded-lg lg:ring-1 lg:ring-edge divide-y divide-line"
            >
              <div class="sticky top-0 z-10 flex items-center gap-3 px-5 py-4 bg-surface lg:static lg:bg-transparent">
                <.display_heading size="panel" count={@filter_count > 0 && @filter_count} count_tone="ink">
                  {gettext("Filters")}
                </.display_heading>
                <.text_link :if={@filter_count > 0} type="button" phx-click="clear_filters" class="ml-auto">
                  {gettext("Clear all")}
                </.text_link>
                <button
                  type="button"
                  phx-click={close_filters()}
                  aria-label={gettext("Close filters")}
                  class={[
                    "lg:hidden flex items-center justify-center w-8 h-8 rounded-lg bg-raised hover:bg-strong text-fg-soft hover:text-fg transition-colors",
                    @filter_count == 0 && "ml-auto"
                  ]}
                >
                  <.icon name="lucide-x" class="w-4 h-4" />
                </button>
              </div>

              <.filter_section :if={@year_counts != []} title={gettext("Release year")}>
                <.year_range counts={@year_counts} from={@params["from"]} to={@params["to"]} />
              </.filter_section>

              <.filter_section title={gettext("Age rating")}>
                <div class="flex flex-wrap gap-1.5">
                  <%= for rating <- @age_ratings do %>
                    <% value = to_string(rating) %>
                    <.pill active={value in @params["age"]}>
                      <input
                        type="checkbox"
                        name="age[]"
                        value={value}
                        checked={value in @params["age"]}
                        class="sr-only"
                      />
                      <span title={Formatters.format_age_rating(rating)}>{short_age_label(value)}</span>
                    </.pill>
                  <% end %>
                </div>
              </.filter_section>

              <.filter_section title={gettext("Read status")}>
                <div class="grid grid-cols-2 gap-1.5">
                  <%= for {label, value} <- @read_statuses do %>
                    <.pill active={(@params["status"] || "") == value} class="text-center">
                      <input
                        type="radio"
                        name="status"
                        value={value}
                        checked={(@params["status"] || "") == value}
                        class="sr-only"
                      />
                      {label}
                    </.pill>
                  <% end %>
                </div>
              </.filter_section>

              <.filter_section :if={@params["type"] in ["all", "series"]} title={gettext("Series status")}>
                <div class="flex flex-wrap gap-1.5">
                  <%= for {label, value} <- @series_statuses do %>
                    <.pill active={(@params["series_status"] || "") == value} class="flex-auto text-center">
                      <input
                        type="radio"
                        name="series_status"
                        value={value}
                        checked={(@params["series_status"] || "") == value}
                        class="sr-only"
                      />
                      {label}
                    </.pill>
                  <% end %>
                </div>
              </.filter_section>

              <.filter_section title={gettext("Creator")}>
                <.creator_picker
                  selected={@selected_creators}
                  match={@params["creator_match"] || "all"}
                  query={@creator_query}
                  suggestions={@creator_suggestions}
                />
                <.ink_select
                  id="filter-role"
                  name="role"
                  label={gettext("Role")}
                  variant="field"
                  prompt={gettext("Any role")}
                  value={@params["role"]}
                  options={Enum.map(@credit_roles, &{&1, &1})}
                />
              </.filter_section>

              <.filter_section :if={length(@sidebar_libraries) > 1} title={gettext("Library")}>
                <.ink_select
                  id="filter-library"
                  name="library"
                  label={gettext("Library")}
                  variant="field"
                  prompt={gettext("All libraries")}
                  value={@params["library"]}
                  options={Enum.map(@sidebar_libraries, &{&1.name, &1.id})}
                />
              </.filter_section>

              <.filter_section :if={length(@formats) > 1} title={gettext("Format")}>
                <div class="flex flex-wrap gap-1.5">
                  <.pill :for={format <- @formats} active={format in @params["format"]}>
                    <input
                      type="checkbox"
                      name="format[]"
                      value={format}
                      checked={format in @params["format"]}
                      class="sr-only"
                    />
                    {String.upcase(format)}
                  </.pill>
                </div>
              </.filter_section>

              <.filter_section :if={@publishers != []} title={gettext("Publisher")}>
                <.ink_select
                  id="filter-publisher"
                  name="publisher"
                  label={gettext("Publisher")}
                  variant="field"
                  prompt={gettext("All publishers")}
                  searchable
                  value={@params["publisher"]}
                  options={Enum.map(@publishers, &{&1.name, &1.id})}
                />
              </.filter_section>

              <.filter_section
                :for={{key, title, placeholder, none_found} <- @facets}
                :if={key in @facets_present || @params[key] != []}
                title={title}
              >
                <.facet_picker
                  key={key}
                  placeholder={placeholder}
                  none_found={none_found}
                  selected={@params[key]}
                  query={if elem(@facet_query, 0) == key, do: elem(@facet_query, 1), else: ""}
                  suggestions={@facet_suggestions}
                />
              </.filter_section>

              <div class="lg:hidden sticky bottom-0 px-5 py-4 bg-surface">
                <.ink_button type="button" phx-click={close_filters()} class="w-full">
                  {ngettext("Show 1 result", "Show %{number} results", @count, number: Format.integer(@count))}
                </.ink_button>
              </div>
            </.panel>
          </aside>
        </form>

        <div
          id="search-filters-backdrop"
          phx-click={close_filters()}
          phx-window-keydown={close_filters()}
          phx-key="Escape"
          class="hidden lg:hidden fixed inset-0 z-40 bg-black/70"
          aria-hidden="true"
        >
        </div>

        <%!-- Type tabs (a 4-up grid on phones, count under label), filter toggle and sort --%>
        <div class="lg:col-start-1 lg:row-start-2 min-w-0 flex flex-wrap items-center justify-between gap-x-4 gap-y-4 pb-4 border-b border-fg/15">
          <div
            class="grid grid-cols-4 gap-1 w-full sm:flex sm:items-center sm:gap-2 sm:w-auto"
            role="tablist"
            aria-label={gettext("Result type")}
          >
            <%= for {label, value} <- @types do %>
              <button
                type="button"
                role="tab"
                aria-selected={to_string(@params["type"] == value)}
                phx-click="set_type"
                phx-value-type={value}
                class={[
                  "flex flex-col items-center gap-1.5 px-1 pt-1.5 pb-1 sm:flex-row sm:gap-2 sm:px-3 sm:pt-1 sm:pb-0.5 font-display font-black uppercase text-xl sm:text-3xl leading-none whitespace-nowrap rounded-sm transition-colors",
                  if(@params["type"] == value,
                    do: "bg-ink text-gray-950 -rotate-2",
                    else: "text-fg-soft hover:text-fg hover:bg-fg/10"
                  )
                ]}
              >
                {label}
                <.sticker
                  :if={@type_counts[value] && @type_counts[value] > 0}
                  size="xs"
                  tilt={false}
                  class={@params["type"] == value && "bg-canvas! text-ink!"}
                >
                  {@type_counts[value]}
                </.sticker>
              </button>
            <% end %>
          </div>
          <div class="flex w-full sm:w-auto items-center gap-2">
            <button
              type="button"
              phx-click={open_filters()}
              class="lg:hidden inline-flex items-center gap-2 h-9 px-4 text-sm font-medium rounded-full border bg-surface border-line-strong text-fg hover:border-line-strong transition-colors"
            >
              <.icon name="lucide-sliders-horizontal" class="w-3.5 h-3.5" /> {gettext("Filters")}
              <span
                :if={@filter_count > 0}
                class="px-1.5 rounded-sm bg-ink text-gray-950 text-xs font-bold tabular-nums"
              >
                {@filter_count}
              </span>
            </button>
            <form id="search-sort" phx-change="sort" class="ml-auto">
              <.ink_select
                id="search-sort-input"
                name="value"
                label={gettext("Sort results")}
                value={@params["sort"]}
                options={Enum.filter(@sort_options, fn {_, value} -> value != "relevance" or @params["q"] != "" end)}
              />
            </form>
          </div>
        </div>

        <%!-- Results --%>
        <div class="lg:col-start-1 lg:row-start-3 space-y-8 min-w-0">
          <div :if={@active != []} class="flex flex-wrap items-center gap-2">
            <%= for {label, key, value} <- @active do %>
              <button
                type="button"
                phx-click="remove_filter"
                phx-value-key={key}
                phx-value-value={value}
                class="inline-flex items-center gap-1.5 pl-2.5 pr-1.5 py-1 text-xs font-semibold rounded-sm bg-surface border border-ink/70 text-ink hover:bg-ink hover:text-gray-950 transition-colors"
              >
                {label}
                <.icon name="lucide-x" class="w-3 h-3" />
              </button>
            <% end %>
            <.text_link type="button" phx-click="clear_filters" class="px-1">{gettext("Clear all")}</.text_link>
          </div>

          <section :if={@collections != []} id="search-collections">
            <.results_heading title={gettext("Collections")} total={length(@collections)} />
            <div class="flex flex-wrap gap-2">
              <.link
                :for={item <- @collections}
                navigate={~p"/collection/#{item.collection.id}"}
                class="inline-flex items-center gap-2 px-3 py-2 rounded-md bg-surface ring-1 ring-edge hover:ring-ink/60 text-fg transition-colors"
              >
                <.icon name="lucide-gallery-vertical-end" class="w-4 h-4 text-muted" />
                <span class="font-semibold">{item.collection.name}</span>
                <span class="text-xs text-muted tabular-nums">{ngettext("1 book", "%{count} books", item.count)}</span>
              </.link>
            </div>
          </section>

          <section :if={@show_series}>
            <.results_heading
              title={gettext("Series")}
              total={@series_total}
              show_all={@params["type"] == "all" and @series_total > 12 and "series"}
            />
            <.cover_grid id={if @params["type"] == "series", do: "page-top"}>
              <.series_card
                :for={{s, i} <- Enum.with_index(@series)}
                series={s}
                class={if @params["type"] == "all", do: preview_class(i)}
              />
            </.cover_grid>
            <.show_more :if={@params["type"] == "all"} total={@series_total} type="series" />
          </section>

          <section :if={@show_standalone_books}>
            <.results_heading
              title={gettext("Books")}
              total={@standalone_books_total}
              show_all={@standalone_books_total > 12 and "standalone"}
            />
            <.cover_grid>
              <.media_card
                :for={{b, i} <- Enum.with_index(@standalone_books)}
                class={preview_class(i)}
                navigate={~p"/book/#{slug_param(b)}"}
                select_id={b.id}
                select_type="book"
                title={book_title(b)}
                cover_url={b.cover && StashixWeb.CoverUrl.book(b)}
                size="m"
                subtitle={book_subtitle(b)}
                progress={book_progress(@progress_map, b)}
                page_count={b.page_count}
                type={:book}
                blurhash={b.cover && b.cover.blurhash}
                library_kind={Stashix.Library.cached_library_kind(b.library_id)}
              />
            </.cover_grid>
            <.show_more total={@standalone_books_total} type="standalone" />
          </section>

          <section :if={@show_books}>
            <.results_heading
              :if={@params["type"] == "all"}
              title={gettext("Issues")}
              total={@books_total}
              show_all={@books_total > 12 and "issue"}
            />
            <.cover_grid id="page-top">
              <.media_card
                :for={{book, i} <- Enum.with_index(@books)}
                class={if @params["type"] == "all", do: preview_class(i)}
                navigate={~p"/book/#{slug_param(book)}"}
                select_id={book.id}
                select_type="book"
                title={book_title(book)}
                cover_url={book.cover && StashixWeb.CoverUrl.book(book)}
                size="m"
                subtitle={book_subtitle(book)}
                progress={book_progress(@progress_map, book)}
                page_count={book.page_count}
                type={:book}
                blurhash={book.cover && book.cover.blurhash}
                library_kind={Stashix.Library.cached_library_kind(book.library_id)}
              />
            </.cover_grid>
            <.show_more :if={@params["type"] == "all"} total={@books_total} type="issue" />
          </section>

          <.pagination page={@page} total_pages={@total_pages} scroll_to="page-top" />

          <%!-- Empty long box --%>
          <.empty_state
            :if={!@loading and !@show_series and !@show_standalone_books and !@show_books and @collections == []}
            ghost="0"
            title={
              if @filter_count > 0 or @params["q"] != "",
                do: gettext("Nothing in the long box"),
                else: gettext("Nothing here yet")
            }
          >
            <span :if={@filter_count > 0 or @params["q"] != ""}>{gettext("Loosen the filters or try another spelling.")}</span>
            <:actions :if={@filter_count > 0}>
              <.ink_button type="button" phx-click="clear_filters">
                <.icon name="lucide-funnel-x" class="w-4 h-4" /> {gettext("Clear filters")}
              </.ink_button>
            </:actions>
          </.empty_state>
        </div>
      </div>
    </.page>
    """
  end

  # The filter drawer below lg; on lg+ the same element is a rail and these do nothing visible.
  defp open_filters do
    JS.add_class("is-open", to: "#search-filters")
    |> JS.remove_class("hidden", to: "#search-filters-backdrop")
  end

  defp close_filters do
    JS.remove_class("is-open", to: "#search-filters")
    |> JS.add_class("hidden", to: "#search-filters-backdrop")
  end

  # The All tab previews whole rows only. The grid is 3/4/5/6/8 columns wide,
  # so each section shows 12 below md, 15 on md, 18 on xl and 16 on 2xl.
  defp preview_class(i) when i >= 16, do: "hidden xl:block 2xl:hidden"
  defp preview_class(15), do: "hidden xl:block"
  defp preview_class(i) when i >= 12, do: "hidden md:block"
  defp preview_class(_), do: nil

  attr :title, :string, required: true
  attr :total, :integer, required: true
  attr :show_all, :any, default: false, doc: "type to switch to, or false"

  defp results_heading(assigns) do
    ~H"""
    <div class="flex items-end justify-between gap-4 mb-4">
      <.display_heading count={Format.integer(@total)}>{@title}</.display_heading>
      <.text_link :if={@show_all} type="button" phx-click="set_type" phx-value-type={@show_all}>
        {gettext("Show all")} <.icon name="lucide-arrow-right" class="w-4 h-4 text-ink" />
      </.text_link>
    </div>
    """
  end

  attr :total, :integer, required: true
  attr :type, :string, required: true

  # "Show N more" under a preview grid. How many cards are visible depends on
  # the column count (see preview_class/1), so each breakpoint gets its own
  # button with the matching remainder.
  defp show_more(assigns) do
    ~H"""
    <button
      :for={
        {shown, visible} <- [
          {12, "flex md:hidden"},
          {15, "hidden md:flex xl:hidden"},
          {18, "hidden xl:flex 2xl:hidden"},
          {16, "hidden 2xl:flex"}
        ]
      }
      :if={@total > shown}
      type="button"
      phx-click="set_type"
      phx-value-type={@type}
      class={[
        visible,
        "group items-center justify-center gap-2.5 w-full mt-4 px-5 py-3 rounded-md border border-line-strong bg-surface text-fg font-display font-extrabold uppercase text-xl leading-none tracking-wide hover:border-ink hover:bg-raised transition-colors"
      ]}
    >
      <.rich_text text={show_more_label(@type, @total - shown)}>
        <:part name="number"><span class="text-ink tabular-nums">{Format.integer(@total - shown)}</span></:part>
      </.rich_text>
      <.icon name="lucide-arrow-right" class="w-4 h-4 text-ink transition-transform group-hover:translate-x-1" />
    </button>
    """
  end

  defp show_more_label("series", n),
    do: ngettext("Show 1 more series", "Show %{number} more series", n, number: rich_marker("number"))

  defp show_more_label("standalone", n),
    do: ngettext("Show 1 more book", "Show %{number} more books", n, number: rich_marker("number"))

  defp show_more_label("issue", n),
    do: ngettext("Show 1 more issue", "Show %{number} more issues", n, number: rich_marker("number"))

  attr :title, :string, required: true
  slot :inner_block, required: true

  defp filter_section(assigns) do
    ~H"""
    <div class="px-5 py-4 space-y-2.5">
      <.eyebrow tag="h3" tone="light">{@title}</.eyebrow>
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :counts, :list, required: true
  attr :from, :string, default: nil
  attr :to, :string, default: nil

  # Histogram of books per year with a two-handle slider underneath. Bars and
  # handles share one linear axis (first..last year); the YearRange hook snaps
  # handles to years that have books and pushes "set_years" on release.
  defp year_range(assigns) do
    {first, _} = List.first(assigns.counts)
    {last, _} = List.last(assigns.counts)
    by_year = Map.new(assigns.counts)
    peak = assigns.counts |> Enum.map(&elem(&1, 1)) |> Enum.max()
    lo = if assigns.from, do: String.to_integer(assigns.from), else: first
    hi = if assigns.to, do: String.to_integer(assigns.to), else: last
    span = max(last - first, 1)

    bars =
      for year <- first..last do
        count = Map.get(by_year, year, 0)

        %{
          year: year,
          count: count,
          # keep tiny counts visible next to much bigger years
          height: if(count > 0, do: max(count / peak * 100, 4), else: 0),
          left: (year - first) / span * 100,
          active: count > 0 and year >= lo and year <= hi
        }
      end

    assigns =
      assign(assigns,
        first: first,
        last: last,
        lo: lo,
        hi: hi,
        bars: bars,
        bar_width: 100 / (last - first + 1),
        span: span,
        total: Enum.sum(for b <- bars, b.active, do: b.count)
      )

    ~H"""
    <div
      id="year-range"
      phx-hook="YearRange"
      data-years={Jason.encode!(Enum.map(@counts, &elem(&1, 0)))}
      data-counts={Jason.encode!(Map.new(@counts))}
      data-min={@first}
      data-max={@last}
      data-any-year={gettext("Any year")}
      data-books={Format.plural_table(&ngettext("1 book", "%{count} books", &1))}
      class="space-y-1.5"
    >
      <div class="flex items-baseline justify-between">
        <span
          data-label
          class="font-display font-bold uppercase text-xl leading-tight tracking-wide text-fg tabular-nums"
        >
          {if @lo == @first and @hi == @last, do: gettext("Any year"), else: "#{@lo} – #{@hi}"}
        </span>
        <span data-total class="text-xs text-muted tabular-nums">{ngettext("1 book", "%{count} books", @total)}</span>
      </div>

      <%!-- Inset by half a thumb so bar centres line up with handle centres --%>
      <div class="relative h-14 mx-[7px]">
        <div
          :for={b <- @bars}
          data-bar
          data-year={b.year}
          data-active={b.active}
          title={"#{b.year}: " <> ngettext("1 book", "%{count} books", b.count)}
          class="absolute bottom-0 -translate-x-1/2 rounded-t-[1px] bg-line-strong data-[active]:bg-violet-500 transition-colors"
          style={"left: #{b.left}%; width: max(#{@bar_width}%, 1px); height: #{b.height}%;"}
        />
      </div>

      <div class="relative h-4">
        <div class="absolute inset-x-[7px] top-1/2 -translate-y-1/2 h-1 rounded-full bg-raised">
          <div
            data-track
            class="absolute inset-y-0 rounded-full bg-violet-500"
            style={"left: #{(@lo - @first) / @span * 100}%; right: #{(@last - @hi) / @span * 100}%;"}
          />
        </div>
        <input
          type="range"
          data-thumb="lo"
          min={@first}
          max={@last}
          value={@lo}
          aria-label={gettext("From year")}
          class="year-range-input"
        />
        <input
          type="range"
          data-thumb="hi"
          min={@first}
          max={@last}
          value={@hi}
          aria-label={gettext("To year")}
          class="year-range-input"
        />
      </div>

      <div class="flex justify-between text-[10px] text-muted tabular-nums">
        <span>{@first}</span>
        <span>{@last}</span>
      </div>

      <%!-- Carry the range along when other filters change --%>
      <input type="hidden" name="from" value={@from} />
      <input type="hidden" name="to" value={@to} />
    </div>
    """
  end

  attr :selected, :list, required: true
  attr :match, :string, required: true
  attr :query, :string, required: true
  attr :suggestions, :list, required: true

  defp creator_picker(assigns) do
    assigns = assign(assigns, :full, length(assigns.selected) >= @max_creators)

    ~H"""
    <div :if={@selected != []} class="flex flex-wrap gap-1.5">
      <.picked :for={c <- @selected} name="creator[]" key="creator" value={c.id} label={c.name} />
    </div>

    <div
      :if={length(@selected) > 1}
      class="grid grid-cols-2 gap-1.5"
      title={gettext("Match books credited to all selected creators, or to any of them")}
    >
      <.pill
        :for={{label, value} <- [{gettext("All of them"), "all"}, {gettext("Any of them"), "any"}]}
        active={@match == value}
        class="text-center"
      >
        <input
          type="radio"
          name="creator_match"
          value={value}
          checked={@match == value}
          class="sr-only"
        />
        {label}
      </.pill>
    </div>

    <div :if={!@full} id="creator-picker" phx-hook="CreatorCombobox" class="relative">
      <input
        id="creator-search"
        type="text"
        name="creator_search"
        value={@query}
        placeholder={if @selected == [], do: gettext("Search creators..."), else: gettext("Add another creator...")}
        autocomplete="off"
        role="combobox"
        aria-autocomplete="list"
        aria-controls="creator-options"
        aria-expanded={to_string(@query != "")}
        phx-debounce="200"
        class={field_class()}
      />
      <div :if={@query != ""} id="creator-options" role="listbox" class={listbox_class()}>
        <button
          :for={c <- @suggestions}
          type="button"
          role="option"
          data-option
          phx-click="select_creator"
          phx-value-id={c.id}
          class={option_class()}
        >
          <span class="truncate">{c.name}</span>
          <span class="shrink-0 text-xs text-muted tabular-nums">{c.credits}</span>
        </button>
        <div :if={@suggestions == []} class="px-3 py-2.5 text-sm text-muted">
          {gettext("No creators found")}
        </div>
      </div>
    </div>
    """
  end

  attr :key, :string, required: true
  attr :placeholder, :string, required: true
  attr :none_found, :string, required: true
  attr :selected, :list, required: true
  attr :query, :string, required: true
  attr :suggestions, :list, required: true

  # Typeahead for a name-based facet; same interaction as the creator picker.
  defp facet_picker(assigns) do
    assigns = assign(assigns, :full, length(assigns.selected) >= @max_facet_names)

    ~H"""
    <div :if={@selected != []} class="flex flex-wrap gap-1.5">
      <.picked :for={name <- @selected} name={"#{@key}[]"} key={@key} value={name} label={name} />
    </div>

    <div :if={!@full} id={"#{@key}-picker"} phx-hook="CreatorCombobox" class="relative">
      <input
        id={"#{@key}-search"}
        type="text"
        name={"#{@key}_search"}
        value={@query}
        placeholder={if @selected == [], do: @placeholder, else: gettext("Add another...")}
        autocomplete="off"
        role="combobox"
        aria-autocomplete="list"
        aria-controls={"#{@key}-options"}
        aria-expanded={to_string(@query != "")}
        phx-debounce="200"
        class={field_class()}
      />
      <div :if={@query != ""} id={"#{@key}-options"} role="listbox" class={listbox_class()}>
        <button
          :for={s <- @suggestions}
          type="button"
          role="option"
          data-option
          phx-click="select_facet"
          phx-value-facet={@key}
          phx-value-name={s.name}
          class={option_class()}
        >
          <span class="truncate">{s.name}</span>
          <span class="shrink-0 text-xs text-muted tabular-nums">{s.books}</span>
        </button>
        <div :if={@suggestions == []} class="px-3 py-2.5 text-sm text-muted">
          {@none_found}
        </div>
      </div>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :key, :string, required: true
  attr :value, :string, required: true
  attr :label, :string, required: true

  # A picked creator/facet value: carries the value in the form, removable.
  defp picked(assigns) do
    ~H"""
    <span class="inline-flex max-w-full items-center gap-1 pl-2.5 pr-1 py-0.5 rounded-sm bg-canvas border border-ink/70 text-xs font-semibold text-ink">
      <input type="hidden" name={@name} value={@value} />
      <span class="truncate">{@label}</span>
      <button
        type="button"
        phx-click="remove_filter"
        phx-value-key={@key}
        phx-value-value={@value}
        aria-label={gettext("Remove %{name}", name: @label)}
        class="p-0.5 rounded-sm hover:bg-ink hover:text-gray-950 transition-colors"
      >
        <.icon name="lucide-x" class="w-3.5 h-3.5" />
      </button>
    </span>
    """
  end

  defp field_class,
    do:
      "w-full bg-raised border border-line-strong rounded-md px-2.5 py-1.5 text-sm text-fg placeholder-muted hover:border-line-strong focus:outline-none focus:border-ink transition-colors"

  defp listbox_class,
    do:
      "absolute z-30 top-full left-0 right-0 mt-1 max-h-72 overflow-y-auto bg-raised border border-line rounded-lg shadow-2xl"

  defp option_class,
    do:
      "w-full flex items-center justify-between gap-2 px-3 py-2 text-left text-sm text-fg-soft hover:bg-strong hover:text-fg data-[active]:bg-ink data-[active]:text-gray-950"
end
