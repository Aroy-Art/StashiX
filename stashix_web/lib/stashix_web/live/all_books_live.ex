# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.AllBooksLive do
  use StashixWeb, :live_view

  alias Stashix.Library
  alias StashixWeb.Live.BrowseList

  on_mount {StashixWeb.Live.Hooks, :require_auth}

  @page_size 48

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("All Books"),
       sort: "title_asc",
       library_id: nil,
       page: 1,
       books: [],
       total: 0,
       total_pages: 1,
       loading: true,
       sort_options: sort_options(:books)
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = BrowseList.assign_params(socket, params)
    {:noreply, load_books(socket, socket.assigns.page)}
  end

  @impl true
  def handle_event(event, params, socket), do: BrowseList.handle_event(event, params, socket, ~p"/books")

  defp load_books(socket, page) do
    opts = [
      access: socket.assigns.browse_access,
      # Prose libraries have no issues: everything is a book.
      type: if(!socket.assigns.books_mode, do: "standalone"),
      sort: socket.assigns.sort,
      library_id: socket.assigns.library_id,
      limit: @page_size,
      offset: (page - 1) * @page_size
    ]

    books = Library.list_all_books(opts)
    total = Library.count_all_books(opts)
    total_pages = max(1, ceil(total / @page_size))
    user_id = socket.assigns.current_user.id
    progress_map = Library.progress_map(user_id, Enum.map(books, & &1.id))

    assign(socket,
      books: books,
      total: total,
      total_pages: total_pages,
      progress_map: progress_map,
      loading: false
    )
  end

  @impl true
  def handle_info({:cover_updated, _}, socket), do: {:noreply, socket}
  def handle_info({:scan_progress, _}, socket), do: {:noreply, socket}
  def handle_info({:book_added, _}, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <% first = List.first(@books) %>
    <.page wide fade cover_src={first && ~p"/api/books/#{first.id}/cover?s=s"}>
      <.page_hero title={gettext("Books")} eyebrow={gettext("Browse")} count={@total > 0 && @total}>
        <:meta>
          <span>
            <span class="text-fg font-semibold">{@total}</span>
            {if @books_mode,
              do: ngettext("book", "books", @total),
              else: ngettext("standalone book", "standalone books", @total)}
          </span>
          <span :if={@total_pages > 1}>{gettext("page %{page} of %{count}", page: @page, count: @total_pages)}</span>
        </:meta>
      </.page_hero>

      <.browse_toolbar
        libraries={@sidebar_libraries}
        library_id={@library_id}
        sort_options={sort_options(:books)}
        sort={@sort}
      />

      <%= if @books != [] do %>
        <.pagination id="page-top" page={@page} total_pages={@total_pages} />
        <.cover_grid>
          <.book_card
            :for={book <- @books}
            book={book}
            read={@progress_map[book.id]}
            as={if @books_mode, do: :novel, else: :book}
          />
        </.cover_grid>
        <.pagination page={@page} total_pages={@total_pages} scroll_to="page-top" />
      <% end %>

      <.empty_state :if={!@loading && @books == []} ghost="0" title={gettext("No books on this shelf")}>
        {if @library_id,
          do: gettext("Nothing in this library yet. Try another one."),
          else: gettext("Scan a library to fill it.")}
      </.empty_state>
    </.page>
    """
  end
end
