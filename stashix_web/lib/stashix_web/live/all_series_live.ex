# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.AllSeriesLive do
  use StashixWeb, :live_view

  alias Stashix.Library
  alias StashixWeb.Live.BrowseList

  on_mount {StashixWeb.Live.Hooks, :require_auth}

  @page_size 48

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("All Series"),
       sort: "title_asc",
       library_id: nil,
       page: 1,
       series: [],
       total: 0,
       total_pages: 1,
       loading: true,
       sort_options: sort_options(:titles)
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = BrowseList.assign_params(socket, params)
    {:noreply, load_series(socket, socket.assigns.page)}
  end

  @impl true
  def handle_event(event, params, socket), do: BrowseList.handle_event(event, params, socket, ~p"/series")

  defp load_series(socket, page) do
    opts = [
      access: socket.assigns.browse_access,
      sort: socket.assigns.sort,
      library_id: socket.assigns.library_id,
      limit: @page_size,
      offset: (page - 1) * @page_size
    ]

    series = Library.list_all_series(opts)
    total = Library.count_all_series(opts)
    total_pages = max(1, ceil(total / @page_size))

    assign(socket, series: series, total: total, total_pages: total_pages, loading: false)
  end

  @impl true
  def handle_info({:cover_updated, _}, socket), do: {:noreply, socket}
  def handle_info({:scan_progress, _}, socket), do: {:noreply, socket}
  def handle_info({:book_added, _}, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <% first = List.first(@series) %>
    <.page wide fade cover_src={first && ~p"/api/series/#{first.id}/cover?s=s"}>
      <.page_hero title={gettext("Series")} eyebrow={gettext("Browse")} count={@total > 0 && @total}>
        <:meta>
          <span>
            <span class="text-fg font-semibold">{@total}</span>
            {ngettext("series", "series", @total)}
          </span>
          <span :if={@total_pages > 1}>{gettext("page %{page} of %{count}", page: @page, count: @total_pages)}</span>
        </:meta>
      </.page_hero>

      <.browse_toolbar
        libraries={@sidebar_libraries}
        library_id={@library_id}
        sort_options={sort_options(:titles)}
        sort={@sort}
      />

      <%= if @series != [] do %>
        <.pagination id="page-top" page={@page} total_pages={@total_pages} />
        <.cover_grid>
          <%= for s <- @series do %>
            <.series_card series={s} novels={@books_mode} />
          <% end %>
        </.cover_grid>
        <.pagination page={@page} total_pages={@total_pages} scroll_to="page-top" />
      <% end %>

      <.empty_state :if={!@loading && @series == []} ghost="0" title={gettext("No series on this shelf")}>
        {if @library_id,
          do: gettext("Nothing in this library yet. Try another one."),
          else: gettext("Scan a library to fill it.")}
      </.empty_state>
    </.page>
    """
  end
end
