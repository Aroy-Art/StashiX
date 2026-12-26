# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.CollectionComponents do
  @moduledoc """
  Page layout shared by the things that hold series, books and issues: a
  library and a publisher. One overview (figures plus a shelf per kind) and
  one paginated grid per kind.
  """
  use Phoenix.Component
  use Gettext, backend: StashixWeb.Gettext

  import StashixWeb.CoreComponents
  import StashixWeb.UI.Icon, only: [icon: 1]
  import StashixWeb.UI.Ink
  import StashixWeb.UI.Page

  @doc """
  `live_action` picks the view: `:show` is the overview, `:series`, `:books`
  and `:issues` are the grids (which read `items`, `total` and the paging and
  sort attrs). `:meta` adds a line under the title on the overview.
  """
  attr :name, :string, required: true
  attr :kind, :string, required: true, doc: ~s("Library" or "Publisher", translated)
  attr :empty_title, :string, required: true, doc: "headline when the collection holds nothing"
  attr :base_path, :string, required: true
  attr :live_action, :atom, required: true
  attr :series_count, :integer, default: 0
  attr :books_count, :integer, default: 0
  attr :issues_count, :integer, default: 0
  attr :recent_series, :list, default: []
  attr :recent_books, :list, default: []
  attr :recent_issues, :list, default: []
  attr :items, :list, default: []
  attr :total, :integer, default: 0
  attr :page, :integer, default: 1
  attr :total_pages, :integer, default: 1
  attr :sort_options, :list, default: []
  attr :sort, :string, default: nil
  attr :progress_map, :map, default: %{}
  attr :loading, :boolean, default: false
  attr :empty_hint, :string, default: nil
  slot :meta

  def collection_page(%{live_action: :show} = assigns) do
    assigns =
      assign(assigns,
        cover_src: overview_cover(assigns),
        empty?: assigns.series_count == 0 and assigns.books_count == 0 and assigns.issues_count == 0
      )

    ~H"""
    <.page wide cover_src={@cover_src}>
      <.crumbs crumbs={[{gettext("Home"), "/"}, {@name, nil}]} />

      <.page_hero title={@name} eyebrow={@kind}>
        <:meta :if={@meta != []}>{render_slot(@meta)}</:meta>
      </.page_hero>

      <.panel :if={!@empty?} variant="indicia">
        <.stat_list class="px-6 py-5">
          <.stat :if={@series_count > 0} label={gettext("Series")} navigate={"#{@base_path}/series"}>{@series_count}</.stat>
          <.stat :if={@books_count > 0} label={gettext("Books")} navigate={"#{@base_path}/books"}>{@books_count}</.stat>
          <.stat :if={@issues_count > 0} label={gettext("Issues")} navigate={"#{@base_path}/issues"}>{@issues_count}</.stat>
        </.stat_list>
      </.panel>

      <.shelf :if={@recent_series != []} id="collection-series" title={gettext("Series")} count={@series_count}>
        <:actions><.view_all to={"#{@base_path}/series"} /></:actions>
        <.series_card :for={s <- @recent_series} series={s} class="flex-shrink-0 w-36" />
      </.shelf>

      <.shelf :if={@recent_books != []} id="collection-books" title={gettext("Books")} count={@books_count}>
        <:actions><.view_all to={"#{@base_path}/books"} /></:actions>
        <.book_card :for={b <- @recent_books} book={b} class="flex-shrink-0 w-36" />
      </.shelf>

      <.shelf :if={@recent_issues != []} id="collection-issues" title={gettext("Issues")} count={@issues_count}>
        <:actions><.view_all to={"#{@base_path}/issues"} /></:actions>
        <.book_card :for={b <- @recent_issues} book={b} as={:issue} class="flex-shrink-0 w-36" />
      </.shelf>

      <.empty_state :if={@empty?} ghost="0" title={@empty_title}>
        {@empty_hint}
      </.empty_state>
    </.page>
    """
  end

  def collection_page(assigns) do
    assigns =
      assign(assigns,
        section: section_label(assigns.live_action),
        cover_src: grid_cover(assigns)
      )

    ~H"""
    <.page wide fade cover_src={@cover_src}>
      <.crumbs crumbs={[{gettext("Home"), "/"}, {@name, @base_path}, {@section, nil}]} />

      <.page_hero title={@section} eyebrow={@name} count={@total > 0 && @total}>
        <:meta>
          <span><span class="text-fg font-semibold">{@total}</span> {String.downcase(@section)}</span>
          <span :if={@total_pages > 1}>page {@page} of {@total_pages}</span>
        </:meta>
      </.page_hero>

      <.browse_toolbar sort_options={@sort_options} sort={@sort} />

      <.pagination id="page-top" page={@page} total_pages={@total_pages} />
      <.cover_grid :if={@items != []}>
        <%= case @live_action do %>
          <% :series -> %>
            <.series_card :for={s <- @items} series={s} />
          <% :books -> %>
            <.book_card :for={b <- @items} book={b} read={@progress_map[b.id]} />
          <% :issues -> %>
            <.book_card :for={b <- @items} book={b} read={@progress_map[b.id]} as={:issue} />
        <% end %>
      </.cover_grid>
      <.pagination page={@page} total_pages={@total_pages} scroll_to="page-top" />

      <.empty_state :if={!@loading && @items == []} ghost="0" title={"No #{String.downcase(@section)} here"} />
    </.page>
    """
  end

  @doc """
  Card for a library or a publisher: a plain panel with an ink left edge and
  halftone dots, a strip of its covers, its name and its counts under ink
  labels. `:menu` sits in the
  top-right corner, outside the link; the default slot is a line below the
  counts.

  `spine` lays it out like `publisher_card/1` from `lg` until `2xl`, where the
  home page puts libraries in a narrow side column: the covers stacked down
  the left and the counts listed beside them, for a much shorter card.
  """
  attr :navigate, :string, required: true
  attr :name, :string, required: true
  attr :covers, :list, default: [], doc: "cover URLs for the strip"
  attr :stats, :list, default: [], doc: "[{label, count}]; zero counts are skipped"
  attr :note, :string, default: nil, doc: "dim text shown when every count is zero"
  attr :icon, :string, default: "lucide-library"
  attr :library_kind, :atom, default: nil, values: [nil, :comics, :books], doc: "see `kind_mark/1`"
  attr :spine, :boolean, default: false
  attr :class, :any, default: nil
  slot :menu
  slot :inner_block

  def collection_card(assigns) do
    assigns = assign(assigns, stats: Enum.filter(assigns.stats, fn {_, n} -> is_integer(n) and n > 0 end))

    ~H"""
    <%!-- A plain panel with the ink left edge and the halftone dots of an
         indicia, without its colour wash, and a strip of covers across the top
         (or down the side, for `spine`). --%>
    <div class={[
      "collection-card group relative overflow-hidden rounded-lg bg-surface border-l-4 border-ink ring-1 ring-edge hover:ring-ink/60 transition-shadow",
      @spine && "lg:max-2xl:flex",
      @class
    ]}>
      <div class="halftone absolute inset-0 pointer-events-none" aria-hidden="true"></div>
      <.link navigate={@navigate} class="absolute inset-0 focus-visible:outline-2 focus-visible:outline-ink z-0">
        <span class="sr-only">{@name}</span>
      </.link>
      <div class={["relative pointer-events-none", @spine && "lg:max-2xl:flex lg:max-2xl:flex-1 lg:max-2xl:min-w-0"]}>
        <div class={[
          "relative flex h-24 bg-canvas overflow-hidden border-b border-fg/10",
          @spine &&
            "lg:max-2xl:w-24 lg:max-2xl:h-auto lg:max-2xl:flex-shrink-0 lg:max-2xl:flex-col lg:max-2xl:border-b-0 lg:max-2xl:border-r"
        ]}>
          <div :if={@covers == []} class="flex-1 flex items-center justify-center">
            <.icon name={@icon} class="w-8 h-8 text-faint" />
          </div>
          <%!-- Positioned so a cover's own size never stretches the strip --%>
          <div :for={url <- @covers} class="relative flex-1 min-w-0 min-h-0 overflow-hidden">
            <img
              src={url}
              alt=""
              loading="lazy"
              class="absolute inset-0 w-full h-full object-cover object-top"
              onerror="this.style.display='none'"
            />
          </div>
          <div
            :if={@covers != []}
            class={[
              "absolute inset-x-0 bottom-0 h-10 bg-gradient-to-t from-gray-950/80 to-transparent",
              @spine && "lg:max-2xl:hidden"
            ]}
          >
          </div>
          <div
            :if={@spine}
            class="hidden lg:max-2xl:block absolute inset-y-0 right-0 w-10 bg-gradient-to-r from-transparent to-gray-950/80"
          >
          </div>
          <.kind_mark
            :if={@library_kind}
            kind={@library_kind}
            class={[
              "absolute top-2 right-2",
              @spine && "lg:max-2xl:top-auto lg:max-2xl:right-auto lg:max-2xl:bottom-2 lg:max-2xl:left-2"
            ]}
          />
        </div>
        <div class={[
          "px-4 pt-3 pb-4",
          @spine && "lg:max-2xl:flex-1 lg:max-2xl:min-w-0 lg:max-2xl:py-3.5"
        ]}>
          <div class="flex items-start justify-between gap-2">
            <p class={[
              "font-display font-black uppercase text-2xl leading-none tracking-wide text-fg truncate group-hover:text-ink transition-colors",
              @spine && "lg:max-2xl:text-xl lg:max-2xl:leading-tight"
            ]}>
              {@name}
            </p>
            <div
              :if={@menu != []}
              class="pointer-events-auto flex-shrink-0 -mt-0.5 -mr-1.5 rounded-full bg-fg/5 ring-1 ring-edge [box-shadow:0_0_8px_5px_color-mix(in_oklab,var(--color-canvas)_90%,transparent)] transition-opacity md:opacity-0 md:group-hover:opacity-100"
            >
              {render_slot(@menu)}
            </div>
          </div>
          <dl :if={@stats != []} class={["flex flex-wrap gap-x-6 gap-y-2 mt-3", @spine && "lg:max-2xl:hidden"]}>
            <.stat :for={{label, count} <- @stats} label={label}>{count}</.stat>
          </dl>
          <%!-- The side column is too narrow for the counts in a row --%>
          <dl :if={@spine and @stats != []} class="hidden lg:max-2xl:flex flex-col gap-0.5 mt-1.5">
            <div :for={{label, count} <- @stats} class="flex items-baseline gap-2">
              <dt class="order-last text-[10px] uppercase tracking-widest text-ink/80 font-semibold">{label}</dt>
              <dd class="text-sm font-bold text-fg tabular-nums">{count}</dd>
            </div>
          </dl>
          <p :if={@stats == [] and @note} class="mt-2 text-xs text-muted">{@note}</p>
          <div :if={@inner_block != []} class="pointer-events-auto mt-2.5">{render_slot(@inner_block)}</div>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Publisher-specific card: narrow cover-spine strip on the left, name + stats on the right.
  """
  attr :id, :string, required: true
  attr :navigate, :string, required: true
  attr :name, :string, required: true
  attr :covers, :list, default: [], doc: "[{url, blurhash}] pairs"
  attr :stats, :list, default: []

  def publisher_card(assigns) do
    assigns = assign(assigns, stats: Enum.filter(assigns.stats, fn {_, n} -> is_integer(n) and n > 0 end))

    ~H"""
    <div class="group relative flex overflow-hidden rounded-lg bg-surface ring-1 ring-edge hover:ring-ink/40 transition-all duration-200">
      <div class="halftone absolute inset-0 pointer-events-none" aria-hidden="true"></div>
      <.link navigate={@navigate} class="relative flex flex-1 min-h-36 focus-visible:outline-2 focus-visible:outline-ink">
        <div class="relative w-24 flex-shrink-0 overflow-hidden bg-canvas">
          <div :if={@covers == []} class="flex h-full items-center justify-center">
            <.icon name="lucide-building" class="w-6 h-6 text-line" />
          </div>
          <div :if={@covers != []} class="flex flex-col h-full">
            <div
              :for={{{url, blurhash}, i} <- Enum.with_index(@covers)}
              class="relative flex-1 min-h-0 overflow-hidden"
            >
              <.blurhash_image
                id={"#{@id}-c#{i}"}
                src={url}
                blurhash={blurhash}
                class="absolute inset-0 w-full h-full object-cover object-left"
              />
            </div>
          </div>
          <div class="absolute inset-y-0 right-0 w-6 bg-gradient-to-r from-transparent to-surface/80 pointer-events-none">
          </div>
        </div>
        <div class="flex-1 min-w-0 flex flex-col justify-center px-4 py-5 border-l border-fg/5">
          <p class="shrink-0 font-display font-black uppercase leading-tight tracking-wide text-fg group-hover:text-ink transition-colors line-clamp-2 text-lg">
            {@name}
          </p>
          <dl :if={@stats != []} class="flex flex-col gap-0.5 mt-2.5">
            <div :for={{label, count} <- @stats} class="flex items-baseline gap-2">
              <dt class="order-last text-[10px] uppercase tracking-widest text-ink/80 font-semibold">{label}</dt>
              <dd class="text-sm font-bold text-fg tabular-nums">{count}</dd>
            </div>
          </dl>
          <p :if={@stats == []} class="mt-1 text-xs text-faint">{gettext("No content")}</p>
        </div>
      </.link>
    </div>
    """
  end

  attr :to, :string, required: true

  def view_all(assigns) do
    ~H"""
    <.text_link navigate={@to}>
      {gettext("View all")} <.icon name="lucide-arrow-right" class="w-4 h-4 text-ink" />
    </.text_link>
    """
  end

  @doc "`stats` for a collection card: series, books and issues, each labelled for its count."
  def count_stats(series, books, issues) do
    [
      {ngettext("series", "series", series || 0), series},
      {ngettext("book", "books", books || 0), books},
      {ngettext("issue", "issues", issues || 0), issues}
    ]
  end

  defp section_label(:series), do: gettext("Series")
  defp section_label(:books), do: gettext("Books")
  defp section_label(:issues), do: gettext("Issues")

  defp overview_cover(%{recent_series: [s | _]}), do: "/api/series/#{s.id}/cover?s=s"
  defp overview_cover(%{recent_books: [b | _]}), do: "/api/books/#{b.id}/cover?s=s"
  defp overview_cover(%{recent_issues: [b | _]}), do: "/api/books/#{b.id}/cover?s=s"
  defp overview_cover(_), do: nil

  defp grid_cover(%{items: []}), do: nil
  defp grid_cover(%{live_action: :series, items: [s | _]}), do: "/api/series/#{s.id}/cover?s=s"
  defp grid_cover(%{items: [b | _]}), do: "/api/books/#{b.id}/cover?s=s"
end
