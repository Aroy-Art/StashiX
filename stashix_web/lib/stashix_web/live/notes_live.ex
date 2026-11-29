# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.NotesLive do
  @moduledoc """
  `/notes`: the user's highlights, notes and bookmarks across every book
  and comic (`Stashix.Annotations.overview/3`), one section per book, the
  most recently annotated first.

  Narrowed by kind (`?kind=`), by words in the quote, note or title
  (`?q=`), and by the Comics / Books switcher (`:browse_access`).
  """
  use StashixWeb, :live_view

  alias Stashix.Annotations
  alias StashixWeb.Live.ReaderAnnotations

  on_mount {StashixWeb.Live.Hooks, :require_auth}

  @kinds ~w(highlight note bookmark)

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, page_title: gettext("Notes"))}

  @impl true
  def handle_params(params, _uri, socket) do
    kind = if params["kind"] in @kinds, do: params["kind"]
    q = String.trim(params["q"] || "")
    %{current_user: user, browse_access: access} = socket.assigns

    groups = Annotations.overview(user.id, access, kind: kind && String.to_existing_atom(kind), q: q)

    {:noreply,
     assign(socket,
       kind: kind,
       q: q,
       groups: groups,
       total: groups |> Enum.map(fn {_, items} -> length(items) end) |> Enum.sum(),
       filtered?: kind != nil or q != ""
     )}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket), do: {:noreply, patch(socket, kind: socket.assigns.kind, q: q)}

  # "All" has no phx-value-kind.
  def handle_event("kind", params, socket), do: {:noreply, patch(socket, kind: params["kind"], q: socket.assigns.q)}

  # Scan broadcasts reach every page through the sidebar subscriptions.
  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  defp patch(socket, params) do
    query = params |> Enum.reject(fn {_, v} -> v in [nil, ""] end)
    push_patch(socket, to: ~p"/notes?#{query}")
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page wide>
      <.page_hero title={gettext("Notes")} eyebrow={gettext("Yours")} count={@total}>
        <:meta>
          <span>{gettext("Highlights, notes and bookmarks from everything you read.")}</span>
        </:meta>
        <:actions>
          <span class="text-xs text-muted">{gettext("Export all")}</span>
          <a href={~p"/api/annotations/export?format=md"} class="text-xs text-fg-soft hover:text-fg underline">
            Markdown
          </a>
          <a href={~p"/api/annotations/export?format=json"} class="text-xs text-fg-soft hover:text-fg underline">
            JSON
          </a>
        </:actions>
      </.page_hero>

      <div class="flex flex-wrap items-center gap-3">
        <form id="notes-search" phx-change="search" phx-submit="search" class="w-full sm:w-80" role="search">
          <.text_input
            type="search"
            name="q"
            value={@q}
            placeholder={gettext("Search your notes")}
            aria-label={gettext("Search your notes")}
            phx-debounce="300"
            autocomplete="off"
          />
        </form>
        <div id="notes-kinds" class="flex flex-wrap gap-1.5" role="group" aria-label={gettext("Kind")}>
          <.pill
            :for={{label, value} <- kind_options()}
            tag="button"
            type="button"
            active={@kind == value}
            aria-pressed={to_string(@kind == value)}
            phx-click="kind"
            phx-value-kind={value}
          >
            {label}
          </.pill>
        </div>
      </div>

      <div :if={@groups == []} id="notes-empty">
        <.empty_state :if={!@filtered?} icon="lucide-notebook-pen" title={gettext("No notes yet")}>
          {gettext("Select text or a panel while reading to highlight it or add a note; they all gather here.")}
        </.empty_state>
        <.empty_state :if={@filtered?} icon="lucide-search-x" title={gettext("Nothing matches")}>
          {gettext("Try other words, or another kind.")}
        </.empty_state>
      </div>

      <div id="notes-books" class="space-y-10 max-w-3xl">
        <.book_notes :for={{book, items} <- @groups} book={book} annotations={items} />
      </div>
    </.page>
    """
  end

  attr :book, :map, required: true
  attr :annotations, :list, required: true

  defp book_notes(assigns) do
    ~H"""
    <section id={"notes-book-#{@book.id}"} class="flex gap-4" aria-labelledby={"notes-book-title-#{@book.id}"}>
      <.link navigate={~p"/book/#{@book}"} class="flex-shrink-0 self-start" tabindex="-1" aria-hidden="true">
        <img
          src={~p"/api/books/#{@book.id}/cover?s=s"}
          alt=""
          loading="lazy"
          class="w-14 sm:w-20 aspect-[2/3] object-cover rounded-sm ring-1 ring-fg/10 bg-raised"
        />
      </.link>
      <div class="flex-1 min-w-0">
        <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1 mb-2">
          <div class="min-w-0">
            <span :if={@book.series} class="block text-[11px] uppercase tracking-[0.14em] text-muted truncate">
              {@book.series.name}
            </span>
            <h2 id={"notes-book-title-#{@book.id}"} class="font-display font-black uppercase tracking-wide text-lg text-fg">
              <.link navigate={~p"/book/#{@book}"} class="hover:text-ink transition-colors">{title(@book)}</.link>
              <span class="ml-1 text-muted font-bold text-sm tabular-nums">{length(@annotations)}</span>
            </h2>
          </div>
          <span class="ml-auto flex items-center gap-2 text-xs">
            <a
              href={~p"/api/books/#{@book.id}/annotations/export?format=md"}
              class="text-fg-soft hover:text-fg underline"
              aria-label={gettext("Export %{title} as Markdown", title: @book.title)}
            >
              Markdown
            </a>
            <a
              href={~p"/api/books/#{@book.id}/annotations/export?format=json"}
              class="text-fg-soft hover:text-fg underline"
              aria-label={gettext("Export %{title} as JSON", title: @book.title)}
            >
              JSON
            </a>
          </span>
        </div>
        <ReaderAnnotations.annotation_list book={@book} annotations={@annotations} />
      </div>
    </section>
    """
  end

  defp kind_options do
    [
      {gettext("All"), nil},
      {gettext("Highlights"), "highlight"},
      {gettext("Notes"), "note"},
      {gettext("Bookmarks"), "bookmark"}
    ]
  end

  defp title(%{issue_number: n, title: t}) when not is_nil(n), do: "##{Decimal.to_string(n, :normal)} – #{t}"
  defp title(%{title: t}), do: t
end
