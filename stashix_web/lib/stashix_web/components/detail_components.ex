# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.DetailComponents do
  @moduledoc "Shared hero pieces for the series and book detail pages."
  use Phoenix.Component
  use Gettext, backend: StashixWeb.Gettext

  alias Phoenix.LiveView.JS
  import StashixWeb.UI.Icon, only: [icon: 1]
  import StashixWeb.CoreComponents, only: [blurhash_image: 1]
  import StashixWeb.UI.Ink, only: [icon_button_class: 0, panel: 1, pill: 1, stat_list: 1, stat: 1]
  import StashixWeb.UI.Menu, only: [ink_menu: 1, menu_item: 1]
  import StashixWeb.UI.Dialog, only: [lightbox: 1, show_lightbox: 1]

  @doc """
  Hero cover with a zoom lightbox. `stack` is a list of extra cover URLs fanned
  out behind the main cover (used for series).

  `covers` (from `cover_slides/2`) are all the covers when there is more than
  one, main first: the hero then wears a `1/N` badge and the lightbox steps
  through them. `cover_actions` is rendered beside each one's caption in the
  lightbox, given the slide.
  """
  attr :id, :string, required: true
  attr :src, :string, default: nil
  attr :full_src, :string, default: nil
  attr :alt, :string, default: ""
  attr :blurhash, :string, default: nil
  attr :stack, :list, default: []
  attr :covers, :list, default: []
  slot :cover_actions

  def hero_cover(assigns) do
    ~H"""
    <div class="cover-stack rise relative w-44 sm:w-52 md:w-60 aspect-[2/3] flex-shrink-0">
      <div
        :for={{url, depth} <- @stack |> Enum.with_index(1) |> Enum.reverse()}
        class="cover-stack-card absolute inset-0 rounded-md overflow-hidden bg-raised ring-1 ring-edge shadow-2xl"
        data-depth={depth}
        aria-hidden="true"
      >
        <img
          src={url}
          alt=""
          loading="lazy"
          class="w-full h-full object-cover opacity-60"
          onerror="this.style.display='none'"
        />
      </div>
      <div class="cover-stack-top group absolute inset-0 rounded-md overflow-hidden bg-raised ring-1 ring-edge shadow-[0_24px_60px_-12px_light-dark(rgba(0,0,0,0.3),rgba(0,0,0,0.9))]">
        <%= if @src do %>
          <.blurhash_image id={@id} src={@src} alt={@alt} blurhash={@blurhash} />
          <button
            phx-click={show_lightbox("#{@id}-lightbox")}
            class="absolute inset-0 flex items-center justify-center bg-black/0 hover:bg-black/30 transition-colors cursor-zoom-in"
            aria-label={gettext("View cover full screen")}
          >
            <.icon
              name="lucide-zoom-in"
              class="w-8 h-8 text-fg opacity-0 group-hover:opacity-100 transition-opacity drop-shadow-lg"
            />
          </button>
          <.pill
            :if={length(@covers) > 1}
            static
            tag="span"
            class="absolute bottom-2 right-2 pointer-events-none"
            title={ngettext("1 cover", "%{count} covers", length(@covers))}
          >
            1/{length(@covers)}
          </.pill>
        <% else %>
          <div class="w-full h-full flex items-center justify-center bg-raised text-muted">
            <.icon name="lucide-layers" class="w-14 h-14" />
          </div>
        <% end %>
      </div>
    </div>

    <.lightbox
      :if={@src}
      id={"#{@id}-lightbox"}
      src={@full_src || @src}
      alt={@alt}
      label={gettext("%{title} cover", title: @alt)}
    >
      <:slide :for={c <- @covers} key={c.cover.id} src={c.src} caption={c.caption}>
        {render_slot(@cover_actions, c)}
      </:slide>
    </.lightbox>
    """
  end

  @doc """
  Lightbox slides for `hero_cover/1` from a list of covers in show order
  (`Stashix.Library.list_book_covers/2`, `list_series_covers/2`): each with
  its full-size URL under `base` (`/api/books/:id/covers`) and a caption,
  "Cover 2 of 4", plus "from the file" for the cover taken from the book
  itself. None when there is only one cover: the hero then shows it alone.
  """
  def cover_slides(covers, base) when length(covers) > 1 do
    count = length(covers)

    for {cover, n} <- Enum.with_index(covers, 1) do
      caption = gettext("Cover %{n} of %{count}", n: n, count: count)

      %{
        cover: cover,
        src: StashixWeb.CoverUrl.put_query("#{base}/#{cover.id}", v: Stashix.Covers.version(cover), s: "xl"),
        caption:
          if(cover.source == :embedded, do: gettext("%{caption} · from the file", caption: caption), else: caption)
      }
    end
  end

  def cover_slides(_covers, _base), do: []

  @doc """
  An admin's ⋯ menu beside a cover in the hero's lightbox: "Use as main
  cover" on one that isn't, "Reset main cover" on a pinned one. Sends
  `pin_cover` / `unpin_cover` with the cover's `id`. Nothing when neither
  applies.
  """
  attr :slide, :map, required: true

  def cover_menu(assigns) do
    ~H"""
    <.ink_menu
      :if={!@slide.cover.main or @slide.cover.pinned}
      id={"cover-menu-#{@slide.cover.id}"}
      align="start"
    >
      <:trigger class={icon_button_class()} label={gettext("Cover options")}>
        <.icon name="lucide-ellipsis" class="w-4 h-4" />
      </:trigger>
      <.menu_item :if={!@slide.cover.main} icon="lucide-pin" phx-click="pin_cover" phx-value-id={@slide.cover.id}>
        {gettext("Use as main cover")}
      </.menu_item>
      <.menu_item
        :if={@slide.cover.pinned}
        icon="lucide-pin-off"
        phx-click="unpin_cover"
        phx-value-id={@slide.cover.id}
      >
        {gettext("Reset main cover")}
      </.menu_item>
    </.ink_menu>
    """
  end

  @doc """
  Long text clamped to a few lines, with a toggle to read the rest. The
  `ClampText` hook shows the toggle only when the text overflows the clamp.
  """
  attr :id, :string, required: true
  attr :text, :string, required: true
  attr :class, :any, default: nil

  def clamp_text(assigns) do
    ~H"""
    <div
      id={@id}
      phx-hook="ClampText"
      phx-mounted={JS.ignore_attributes(["data-expanded", "data-overflow"])}
      class="group/clamp"
    >
      <p
        id={"#{@id}-text"}
        class={[
          "whitespace-pre-line line-clamp-6 group-data-expanded/clamp:line-clamp-none",
          @class
        ]}
      >
        {@text}
      </p>
      <button
        type="button"
        phx-click={JS.toggle_attribute({"data-expanded", ""}, to: "##{@id}")}
        aria-controls={"#{@id}-text"}
        class="mt-2 hidden group-data-overflow/clamp:inline-flex items-center text-sm font-medium text-ink hover:text-fg underline decoration-2 decoration-violet-600 hover:decoration-violet-500 underline-offset-4 transition-colors"
      >
        <span class="group-data-expanded/clamp:hidden">{gettext("Show more")}</span>
        <span class="hidden group-data-expanded/clamp:inline">{gettext("Show less")}</span>
      </button>
    </div>
    """
  end

  @doc "Fine-print row of facts, like the indicia at the foot of a comic's first page."
  slot :item do
    attr :label, :string, required: true
    attr :show, :boolean
  end

  def indicia(assigns) do
    assigns = assign(assigns, item: Enum.filter(assigns.item, &Map.get(&1, :show, true)))

    ~H"""
    <.panel :if={@item != []} variant="indicia">
      <.stat_list class="px-6 py-5">
        <.stat :for={item <- @item} label={item.label}>{render_slot(item)}</.stat>
      </.stat_list>
    </.panel>
    """
  end
end
