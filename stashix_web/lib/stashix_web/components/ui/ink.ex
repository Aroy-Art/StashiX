# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.UI.Ink do
  @moduledoc """
  Primitives of the "ink" design language: buttons, type, labels and panels.

  Components take a `class` for layout only (margins, position, responsive
  visibility). Looks are picked with attrs so the recipes stay in one place.
  Specimens of everything here live at `/dev/ui`.
  """
  use Phoenix.Component

  import StashixWeb.UI.Icon, only: [icon: 1]

  @link_attrs ~w(navigate patch href replace method download target rel)
  @button_attrs ~w(type disabled form name value)

  # ---------------------------------------------------------------------------
  # Buttons and links
  # ---------------------------------------------------------------------------

  @doc """
  Call-to-action in display type. Renders a link when given `navigate`, `patch`
  or `href`, a `<button>` otherwise.

  `primary` carries the hard ink offset shadow and is meant to appear once per
  view; `ghost` is the quiet companion next to it; `warning` is for actions
  that are safe but heavy (a forced rescan); `danger` is for destructive ones.
  """
  attr :variant, :string, default: "primary", values: ~w(primary ghost warning danger)
  attr :size, :string, default: "lg", values: ~w(md lg)
  attr :class, :any, default: nil
  attr :rest, :global, include: @link_attrs ++ @button_attrs
  slot :inner_block, required: true

  def ink_button(assigns) do
    ~H"""
    <.clickable
      class={[ink_button_class(@variant, @size), @class]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.clickable>
    """
  end

  @doc "Classes of an `ink_button/1`, for a control that cannot be one (a menu trigger)."
  def ink_button_class(variant \\ "primary", size \\ "lg"),
    do: [button_class(variant, size), "whitespace-nowrap disabled:opacity-40 disabled:pointer-events-none"]

  defp button_class("primary", size),
    do: [
      "ink-btn inline-flex items-center justify-center bg-violet-600 hover:bg-violet-500 text-white font-display font-extrabold uppercase tracking-wide rounded-md",
      primary_size(size)
    ]

  defp button_class("ghost", size),
    do: [
      "inline-flex items-center justify-center rounded-md ring-1 ring-edge bg-fg/[0.04] hover:bg-fg/[0.1] hover:ring-edge-hover text-fg-soft hover:text-fg font-display font-bold uppercase tracking-wide transition-colors",
      quiet_size(size)
    ]

  defp button_class("warning", size),
    do: [
      "inline-flex items-center justify-center rounded-md ring-1 ring-amber-400/40 bg-amber-400/[0.06] hover:bg-amber-400/15 hover:ring-amber-300 text-warn hover:text-warn font-display font-bold uppercase tracking-wide transition-colors",
      quiet_size(size)
    ]

  defp button_class("danger", size),
    do: [
      "inline-flex items-center justify-center rounded-md ring-1 ring-red-500/50 bg-red-500/10 hover:bg-red-500/25 hover:ring-red-400 text-danger hover:text-danger font-display font-bold uppercase tracking-wide transition-colors",
      quiet_size(size)
    ]

  defp primary_size("lg"), do: "gap-2.5 px-6 py-2.5 text-xl"
  defp primary_size("md"), do: "gap-2 px-4 py-1.5 text-base"
  defp quiet_size("lg"), do: "gap-2 px-4 py-2.5"
  defp quiet_size("md"), do: "gap-1.5 px-3 py-1.5 text-sm"

  @doc """
  Primary action joined to a second control (usually a menu trigger) under one
  shared ink shadow. The main half takes the link/button attrs; whatever goes
  in `:aside` is rendered flush against its right edge.
  """
  attr :class, :any, default: nil
  attr :rest, :global, include: @link_attrs ++ @button_attrs
  slot :inner_block, required: true
  slot :aside, required: true

  def split_button(assigns) do
    ~H"""
    <div class={["ink-split inline-flex items-stretch rounded-md", @class]}>
      <.clickable
        class="inline-flex items-center gap-2.5 px-6 py-2.5 bg-violet-600 hover:bg-violet-500 text-white font-display font-extrabold uppercase text-xl tracking-wide rounded-l-md transition-colors"
        {@rest}
      >
        {render_slot(@inner_block)}
      </.clickable>
      {render_slot(@aside)}
    </div>
    """
  end

  @doc """
  The secondary actions beside a page's `split_button/1`. On a phone the
  split button takes the full width and these sit in an even row beneath it,
  icon over label (give each `tone="action"`, or `text_link_class("action")`
  for a menu trigger). From `sm` up the wrapper vanishes and they flow in the
  surrounding row as before.
  """
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def action_bar(assigns) do
    ~H"""
    <div class={["flex max-sm:w-full max-sm:*:flex-1 max-sm:*:justify-center sm:contents", @class]}>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc "Class for a `split_button/1` in a row with an `action_bar/1`: full width on phones."
  def split_full_on_phone, do: "max-sm:w-full max-sm:[&>:first-child]:flex-1 max-sm:[&>:first-child]:justify-center"

  @doc "Class for the right half of a `split_button/1`."
  def split_aside_class,
    do:
      "flex items-center px-2.5 bg-violet-600 hover:bg-violet-500 text-white rounded-r-md border-l border-violet-400/40 transition-colors"

  @doc "Round glass button holding a single icon. `label` is the accessible name."
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :class, :any, default: nil
  attr :rest, :global, include: @link_attrs ++ @button_attrs

  def icon_button(assigns) do
    ~H"""
    <.clickable aria-label={@label} class={[icon_button_class(), @class]} {@rest}>
      <.icon name={@icon} class="w-4 h-4" />
    </.clickable>
    """
  end

  @doc "Classes of an `icon_button/1`, for a control that cannot be one (a menu trigger)."
  def icon_button_class,
    do:
      "flex items-center justify-center w-8 h-8 rounded-full bg-fg/5 hover:bg-fg/15 text-fg-soft hover:text-fg backdrop-blur-sm transition-colors flex-shrink-0 disabled:opacity-40 disabled:pointer-events-none"

  @doc """
  Underlined inline action. `accent` has the heavy violet underline used for
  "Show all" / "Clear all"; `subtle` is a thin white one for secondary links;
  `ink` is a secondary link that should still catch the eye (Download): a
  heavy aqua bar level with the bottom of the button next to it. `action` is
  `ink` for the actions beside a page's main button (Download, Collection,
  Share): inside an `action_bar/1` on a phone it stacks its icon over its
  label and fills an equal share of the row.
  """
  attr :tone, :string, default: "accent", values: ~w(accent subtle ink action)
  attr :class, :any, default: nil
  attr :rest, :global, include: @link_attrs ++ @button_attrs
  slot :inner_block, required: true

  def text_link(assigns) do
    ~H"""
    <.clickable class={[text_link_class(@tone), @class]} {@rest}>
      {render_slot(@inner_block)}
    </.clickable>
    """
  end

  @doc "Classes of a `text_link/1`, for a control that cannot be one (a menu trigger)."
  # `ink` draws its underline as a bar under a link stretched to the row's
  # height, nudged 2px below it so it lines up with the offset shadow of the
  # button beside it (and takes that shadow's colour).
  def text_link_class("ink"),
    do:
      "relative inline-flex items-center gap-2 self-stretch mx-3 py-1 text-sm font-medium text-fg-soft hover:text-fg transition-colors after:absolute after:-inset-x-2 after:-bottom-0.5 after:h-1 after:rounded-full after:bg-pop after:transition-[left,right] hover:after:-inset-x-3"

  def text_link_class("action"),
    do: [
      text_link_class("ink"),
      "max-sm:flex-col max-sm:justify-center max-sm:gap-1 max-sm:mx-0 max-sm:w-full max-sm:text-xs"
    ]

  def text_link_class(tone),
    do: [
      "inline-flex items-center font-medium hover:text-fg underline underline-offset-4 transition-colors disabled:text-faint disabled:no-underline disabled:pointer-events-none",
      if(tone == "accent",
        do: "gap-1.5 text-sm md:text-base text-fg-soft decoration-2 decoration-accent hover:decoration-accent",
        else: "gap-2 text-sm text-fg-soft decoration-fg/25 hover:decoration-fg"
      )
    ]

  # ---------------------------------------------------------------------------
  # Type and labels
  # ---------------------------------------------------------------------------

  @doc """
  Small tracked uppercase label that sits above a headline or names a section.

  Sizes: `md` (11px) over hero headlines and filter groups, `sm` (10px) for
  field and fact labels, `xs` (9px) inside dense detail grids.
  """
  attr :tag, :string, default: "p"
  attr :tone, :string, default: "violet", values: ~w(violet muted ink light)
  attr :size, :string, default: "md", values: ~w(xs sm md)
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  def eyebrow(assigns) do
    ~H"""
    <.dynamic_tag
      tag_name={@tag}
      class={["font-bold uppercase", eyebrow_size(@size), eyebrow_tone(@tone), @class]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  defp eyebrow_size("md"), do: "text-[11px] tracking-[0.2em]"
  defp eyebrow_size("sm"), do: "text-[10px] tracking-[0.18em]"
  defp eyebrow_size("xs"), do: "text-[9px] tracking-[0.14em]"

  defp eyebrow_tone("violet"), do: "text-accent"
  defp eyebrow_tone("muted"), do: "text-muted"
  defp eyebrow_tone("ink"), do: "text-ink/80"
  defp eyebrow_tone("light"), do: "text-fg-soft"

  @doc """
  Heading in the display face. `hero` is the page title, `section` heads a
  block of content, `panel` heads a side panel. `count` adds a trailing figure.
  """
  attr :level, :integer, default: 2, values: [1, 2, 3]
  attr :size, :string, default: "section", values: ~w(hero section panel)
  attr :count, :any, default: nil
  attr :count_tone, :string, default: "muted", values: ~w(muted ink)
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  def display_heading(assigns) do
    ~H"""
    <.dynamic_tag
      tag_name={"h#{@level}"}
      class={["font-display font-black uppercase text-fg", heading_size(@size), @class]}
      {@rest}
    >
      {render_slot(@inner_block)}
      <span
        :if={@count}
        class={["tabular-nums", if(@count_tone == "ink", do: "text-ink", else: "text-muted")]}
      >
        {@count}
      </span>
    </.dynamic_tag>
    """
  end

  defp heading_size("hero"), do: "text-5xl md:text-7xl leading-[0.88] text-balance break-words"
  defp heading_size("section"), do: "text-3xl leading-none"
  defp heading_size("panel"), do: "text-2xl leading-none"

  @doc """
  Oversized outlined figure that sits behind a hero. Decorative: hidden from
  assistive tech and from the pointer. Size and position come from `class`.
  """
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def ghost_numeral(assigns) do
    ~H"""
    <span class={["ghost-numeral pointer-events-none", @class]} aria-hidden="true">
      {render_slot(@inner_block)}
    </span>
    """
  end

  @doc "Ink label in black display type: issue numbers, counts. Tilted unless `tilt` is false."
  attr :size, :string, default: "sm", values: ~w(xs sm md lg)
  attr :tilt, :boolean, default: true
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  def sticker(assigns) do
    ~H"""
    <span
      class={[
        "inline-block bg-ink text-zinc-950 font-display font-black rounded-sm tabular-nums",
        sticker_size(@size),
        @tilt && "sticker",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp sticker_size("xs"), do: "px-1.5 text-xs leading-normal"
  defp sticker_size("sm"), do: "px-1.5 text-base leading-tight"
  defp sticker_size("md"), do: "px-2.5 py-0.5 text-lg leading-tight uppercase"
  defp sticker_size("lg"), do: "px-2 pt-0.5 text-2xl leading-none"

  @doc "Keyboard hint: one key cap per entry in `keys`."
  attr :keys, :list, required: true
  attr :class, :any, default: nil

  def kbd(assigns) do
    ~H"""
    <kbd class={["inline-flex items-center gap-1 pointer-events-none", @class]}>
      <span
        :for={key <- @keys}
        class="text-[10px] font-semibold text-fg-soft bg-surface/80 border border-fg/20 rounded px-1.5 py-0.5 leading-none"
      >
        {key}
      </span>
    </kbd>
    """
  end

  # ---------------------------------------------------------------------------
  # Pills, chips, panels and figures
  # ---------------------------------------------------------------------------

  @doc """
  Rounded toggle: ink when `active`. Wrap a visually hidden checkbox or radio
  with the default `label` tag, or use `tag="button"` with a `phx-click`.
  With `static` (and `tag="span"`) it is only a label in the same shape.
  """
  attr :active, :boolean, default: false
  attr :static, :boolean, default: false, doc: "a label, not a control: no pointer cursor, no hover"
  attr :tag, :string, default: "label", values: ~w(label button span)
  attr :class, :any, default: nil
  attr :rest, :global, include: @button_attrs
  slot :inner_block, required: true

  def pill(assigns) do
    ~H"""
    <.dynamic_tag
      tag_name={@tag}
      class={[
        "px-2.5 py-1 text-xs rounded-full border",
        !@static &&
          "cursor-pointer select-none transition-colors has-[:focus-visible]:ring-2 has-[:focus-visible]:ring-fg",
        cond do
          @active -> "bg-ink border-ink text-gray-950 font-semibold"
          @static -> "inline-block bg-raised border-line-strong text-fg-soft tabular-nums"
          true -> "bg-raised border-line-strong text-fg-soft hover:border-line-strong hover:text-fg"
        end,
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  @doc """
  Small tag for a name in a list (genre, character, link). Given `navigate` or
  `href` it is a link that lights up in ink; otherwise a flat label. `count`
  adds a dimmed figure after the name.
  """
  attr :count, :any, default: nil
  attr :class, :any, default: nil
  attr :rest, :global, include: @link_attrs
  slot :inner_block, required: true

  def chip(assigns) do
    assigns = assign(assigns, link?: Enum.any?(~w(navigate patch href)a, &Map.has_key?(assigns.rest, &1)))

    ~H"""
    <.link
      :if={@link?}
      class={[
        "inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full bg-fg/5 border border-edge text-xs text-fg-soft hover:bg-ink/15 hover:border-ink hover:text-fg transition-colors",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
      <span :if={@count} class="text-muted">{@count}</span>
    </.link>
    <span
      :if={!@link?}
      class={[
        "inline-flex items-center gap-1 px-2 py-0.5 rounded-md bg-raised/70 border border-line text-xs text-fg-soft",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
      <span :if={@count} class="text-muted">{@count}</span>
    </span>
    """
  end

  @doc """
  Surface for grouped content.

    * `plain` — gray-900 card with a hairline ring
    * `indicia` — violet-to-ink wash under halftone dots with an ink left edge,
      for a row of facts
    * `rail` — plain card on an ink-to-violet backing that shows as a 4px edge
      down its right side, for filter and side panels

  `class` goes on the outer element. `inner_class` styles the card inside a
  `rail` and replaces its default rounding and ring.
  """
  attr :variant, :string, default: "plain", values: ~w(plain indicia rail)
  attr :class, :any, default: nil
  attr :inner_class, :any, default: "rounded-lg ring-1 ring-edge"
  attr :rest, :global
  slot :inner_block, required: true

  def panel(%{variant: "indicia"} = assigns) do
    ~H"""
    <div
      class={["indicia relative overflow-hidden rounded-lg border-l-4 border-ink ring-1 ring-edge", @class]}
      {@rest}
    >
      <div class="halftone absolute inset-0" aria-hidden="true"></div>
      <div class="relative">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  def panel(%{variant: "rail"} = assigns) do
    ~H"""
    <div class={["ink-rail flex", @class || "rounded-lg"]} {@rest}>
      <div class={["relative flex-1 min-w-0 bg-surface", @inner_class]}>
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  def panel(assigns) do
    ~H"""
    <div class={["bg-surface rounded-lg ring-1 ring-edge", @class]} {@rest}>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  Wrapping row of `stat/1`s. With `inline`, from the `lg` breakpoint up each
  label sits after its value ("350 SERIES") instead of above it, for a strip that should
  stay one line tall where there is width to spare.
  """
  attr :inline, :boolean, default: false
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def stat_list(assigns) do
    ~H"""
    <dl data-inline={@inline} class={["group/stats flex flex-wrap gap-x-10 gap-y-4", @class]}>
      {render_slot(@inner_block)}
    </dl>
    """
  end

  @doc """
  A labelled figure: small ink label over a value in display type. Goes inside
  a `stat_list/1`. With `navigate` the value is a link.
  """
  attr :label, :string, required: true
  attr :navigate, :string, default: nil
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def stat(assigns) do
    ~H"""
    <div class={[
      "min-w-0 lg:group-data-[inline]/stats:flex lg:group-data-[inline]/stats:flex-row-reverse lg:group-data-[inline]/stats:justify-end lg:group-data-[inline]/stats:items-baseline lg:group-data-[inline]/stats:gap-2",
      @class
    ]}>
      <.eyebrow tag="dt" size="sm" tone="ink" class="mb-1 lg:group-data-[inline]/stats:mb-0">{@label}</.eyebrow>
      <dd class="font-display font-bold uppercase text-xl leading-tight tracking-wide text-fg tabular-nums">
        <.link :if={@navigate} navigate={@navigate} class="hover:text-ink transition-colors">
          {render_slot(@inner_block)}
        </.link>
        <span :if={!@navigate}>{render_slot(@inner_block)}</span>
      </dd>
    </div>
    """
  end

  @doc """
  Thin progress track. `value` is a fraction from 0 to 1; the fill turns green
  at 1. Height and position come from `class`.
  """
  attr :value, :float, required: true
  attr :label, :string, default: nil, doc: "accessible name; the bar is decorative without one"
  attr :rounded, :boolean, default: true
  attr :track, :string, default: "bg-fg/10"
  attr :class, :any, default: nil
  attr :rest, :global

  def progress_bar(assigns) do
    assigns = assign(assigns, pct: round(min(max(assigns.value, 0.0), 1.0) * 100))

    ~H"""
    <div
      class={["overflow-hidden", @track, @rounded && "rounded-full", @class]}
      role={if @label, do: "progressbar"}
      aria-label={@label}
      aria-valuemin={@label && "0"}
      aria-valuemax={@label && "100"}
      aria-valuenow={@label && @pct}
      aria-hidden={if !@label, do: "true"}
      {@rest}
    >
      <div
        class={[
          "h-full transition-all",
          @rounded && "rounded-full",
          if(@value >= 1.0, do: "bg-green-500", else: "bg-violet-500")
        ]}
        style={"width: #{@pct}%"}
      >
      </div>
    </div>
    """
  end

  @doc """
  Progress as a row of blocks filling in ink, like the run of a series.
  `value` is a fraction from 0 to 1; `nil` means "working, amount unknown".
  """
  attr :value, :any, required: true
  attr :segments, :integer, default: 24
  attr :label, :string, default: nil, doc: "accessible name; the bar is decorative without one"
  attr :class, :any, default: nil

  def run_bar(assigns) do
    filled = if assigns.value, do: trunc(min(max(assigns.value, 0.0), 1.0) * assigns.segments), else: 0
    assigns = assign(assigns, filled: filled, pct: assigns.value && round(min(max(assigns.value, 0.0), 1.0) * 100))

    ~H"""
    <div
      class={["flex items-stretch gap-[2px] h-2", @class]}
      role={if @label, do: "progressbar"}
      aria-label={@label}
      aria-valuemin={@label && @pct && "0"}
      aria-valuemax={@label && @pct && "100"}
      aria-valuenow={@label && @pct}
      aria-hidden={if !@label, do: "true"}
    >
      <span
        :for={i <- 1..@segments}
        class={[
          "flex-1 min-w-0 rounded-[1px]",
          cond do
            is_nil(@value) -> "bg-ink/25 animate-pulse"
            i <= @filled -> "bg-ink"
            i == @filled + 1 and @filled < @segments -> "bg-ink/40 animate-pulse"
            true -> "bg-fg/10"
          end
        ]}
      ></span>
    </div>
    """
  end

  attr :class, :any, default: nil
  attr :rest, :global, include: @link_attrs ++ @button_attrs
  slot :inner_block, required: true

  defp clickable(assigns) do
    assigns = assign(assigns, link?: Enum.any?(~w(navigate patch href)a, &Map.has_key?(assigns.rest, &1)))

    ~H"""
    <.link :if={@link?} class={@class} {@rest}>{render_slot(@inner_block)}</.link>
    <button :if={!@link?} class={@class} {@rest}>{render_slot(@inner_block)}</button>
    """
  end
end
