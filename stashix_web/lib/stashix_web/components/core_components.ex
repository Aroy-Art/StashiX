# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.CoreComponents do
  @moduledoc """
  App-level components built from the `StashixWeb.UI` primitives: flash
  messages, the confirm dialog, cover cards and rows for books and series,
  the browse toolbar, pagination and the library menu.

  Primitives (buttons, fields, menus, dialogs, page furniture) live under
  `lib/stashix_web/components/ui/`.
  """
  use Phoenix.Component
  use Gettext, backend: StashixWeb.Gettext

  import StashixWeb.UI.Icon
  import StashixWeb.SlugParam
  import StashixWeb.UI.Dialog, only: [dialog: 1, dialog_footer: 1]
  import StashixWeb.UI.Forms, only: [checkbox: 1]
  import StashixWeb.UI.Ink, only: [eyebrow: 1, icon_button: 1, ink_button: 1, pill: 1, sticker: 1, progress_bar: 1]
  import StashixWeb.UI.Menu, only: [ink_menu: 1, ink_select: 1, menu_item: 1, menu_separator: 1]

  alias Phoenix.LiveView.JS

  @doc """
  Renders flash notices.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash kind={:info} phx-mounted={show("#flash")}>Welcome Back!</.flash>
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :auto_dismiss, :boolean, default: false, doc: "clear itself after a few seconds"
  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      phx-mounted={@auto_dismiss && JS.dispatch("stashix:flash-shown")}
      role="alert"
      class={[
        "flash-caption relative w-80 sm:w-96 max-w-full pl-4 pr-10 py-3 cursor-pointer pointer-events-auto",
        @kind == :info && "flash-caption-info bg-ink text-zinc-950",
        @kind == :error && "flash-caption-error bg-red-600 text-white"
      ]}
      {@rest}
    >
      <p :if={@title} class="font-display font-black uppercase text-xl leading-none tracking-wide">{@title}</p>
      <p class="mt-1 text-sm font-semibold leading-5">{msg}</p>
      <button
        type="button"
        class="absolute top-1.5 right-1.5 p-1.5 rounded-sm opacity-60 hover:opacity-100 hover:bg-black/15 transition"
        aria-label={gettext("Close")}
      >
        <.icon name="lucide-x" class="h-4 w-4" />
      </button>
    </div>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} class="fixed bottom-5 right-5 left-5 sm:left-auto z-50 flex flex-col items-end gap-5 pointer-events-none">
      <.flash kind={:info} title={gettext("Success!")} flash={@flash} auto_dismiss />
      <.flash kind={:error} title={gettext("Error!")} flash={@flash} />
      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error")}
        phx-connected={hide("#client-error")}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="lucide-loader-circle" class="ml-1 h-3 w-3 animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error")}
        phx-connected={hide("#server-error")}
        hidden
      >
        {gettext("Hang in there while we get back on track")}
        <.icon name="lucide-loader-circle" class="ml-1 h-3 w-3 animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Renders a dark-themed confirmation dialog driven by server state.

  Pass a `confirm` map with keys `:title`, `:message`, `:event`, and optionally
  `:params` (map of extra phx-value bindings). When non-nil the dialog is shown.
  The host LiveView must handle `"confirm_action"` and `"cancel_confirm"` events.

  ## Example

      <.confirm_dialog confirm={@pending_confirm} />
  """
  attr :confirm, :map, default: nil

  def confirm_dialog(assigns) do
    ~H"""
    <.dialog
      :if={@confirm}
      id="confirm-dialog"
      size="sm"
      title={@confirm.title}
      on_close={JS.push("cancel_confirm")}
    >
      <p class="text-sm text-fg-soft">{@confirm.message}</p>
      <.dialog_footer>
        <.ink_button type="button" variant="ghost" size="md" phx-click="cancel_confirm">{gettext("Cancel")}</.ink_button>
        <.ink_button type="button" variant="danger" size="md" phx-click="confirm_action">
          {@confirm[:confirm_label] || gettext("Confirm")}
        </.ink_button>
      </.dialog_footer>
    </.dialog>
    """
  end

  ## JS Commands

  @doc """
  A form field's first error, translated, once the form was submitted
  (its source has an action); nil otherwise. For `<.field error={...}>`.
  """
  def field_error(%Phoenix.HTML.FormField{errors: [error | _], form: form}),
    do: if(form.source.action, do: translate_error(error))

  def field_error(%Phoenix.HTML.FormField{}), do: nil

  @doc """
  A changeset error `{message, opts}` in the user's language, from the
  `errors` domain. Messages Ecto and our schemas produce are listed in
  priv/gettext/errors.pot.
  """
  def translate_error({msg, opts}) do
    if count = opts[:count] do
      Gettext.dngettext(StashixWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(StashixWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  A translated sentence with markup inside it, kept whole for translators.
  Bind each placeholder to `rich_marker/1` and fill it with a `:part` of the
  same name:

      <.rich_text text={gettext("See %{link}.", link: rich_marker("link"))}>
        <:part name="link"><.link navigate="/x">{gettext("here")}</.link></:part>
      </.rich_text>
  """
  attr :text, :string, required: true

  slot :part do
    attr :name, :string, required: true
  end

  def rich_text(assigns) do
    pieces =
      assigns.text
      |> String.split(<<0>>)
      |> Enum.with_index()
      |> Enum.map(fn
        {text, i} when rem(i, 2) == 0 -> {:text, text}
        {name, _} -> {:part, Enum.find(assigns.part, &(&1.name == name))}
      end)

    assigns = assign(assigns, :pieces, pieces)

    # :for on one tag, so no whitespace lands between the pieces of the sentence.
    ~H"""
    <.rich_piece :for={piece <- @pieces} piece={piece} />
    """
  end

  attr :piece, :any, required: true

  defp rich_piece(%{piece: {:text, text}} = assigns), do: assigns |> assign(:text, text) |> text_piece()
  defp rich_piece(%{piece: {:part, nil}} = assigns), do: ~H""
  defp rich_piece(%{piece: {:part, part}} = assigns), do: assigns |> assign(:part, part) |> part_piece()

  defp text_piece(assigns), do: ~H"{@text}"
  defp part_piece(assigns), do: ~H"{render_slot(@part)}"

  @doc "Placeholder value for `rich_text/1`."
  def rich_marker(name), do: <<0>> <> to_string(name) <> <<0>>

  @doc """
  A date or time, formatted by the browser in the page language and, for
  times, the viewer's time zone (the `LocalTime` hook in assets/js/hooks).
  The server renders a neutral ISO form until then.

  Formats: `date` (12 Nov 2026), `datetime` (12 Nov 2026, 14:03), `month`
  (November 2026), `month_short` (Nov 2026). Naive date-times are UTC.
  """
  attr :id, :string, required: true
  attr :value, :any, required: true, doc: "a Date, DateTime or NaiveDateTime"
  attr :format, :string, default: "date", values: ~w(date datetime month month_short)
  attr :rest, :global

  def local_time(assigns) do
    assigns = assign(assigns, iso: iso8601(assigns.value), fallback: fallback_time(assigns.value, assigns.format))

    ~H"""
    <time id={@id} datetime={@iso} data-format={@format} phx-hook="LocalTime" {@rest}>{@fallback}</time>
    """
  end

  defp iso8601(%NaiveDateTime{} = dt), do: dt |> DateTime.from_naive!("Etc/UTC") |> iso8601()
  defp iso8601(%DateTime{} = dt), do: dt |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp iso8601(%Date{} = d), do: Date.to_iso8601(d)

  defp fallback_time(value, format) when format in ~w(month month_short), do: Calendar.strftime(value, "%Y-%m")
  defp fallback_time(%Date{} = d, _format), do: Date.to_iso8601(d)
  defp fallback_time(value, "datetime"), do: Calendar.strftime(value, "%Y-%m-%d %H:%M")
  defp fallback_time(value, _format), do: Calendar.strftime(value, "%Y-%m-%d")

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition:
        {"transition-all transform ease-out duration-300", "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all transform ease-in duration-200", "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  attr :id, :string, required: true
  attr :src, :string, required: true
  attr :alt, :string, default: ""
  attr :blurhash, :string, default: nil
  attr :class, :string, default: "w-full h-full object-cover block"
  attr :onerror, :string, default: nil

  def blurhash_image(assigns) do
    ~H"""
    <canvas
      :if={@blurhash}
      id={"bh-#{@id}"}
      width="32"
      height="48"
      class="absolute inset-0 w-full h-full"
      style="filter:blur(6px);transform:scale(1.05)"
    ></canvas>
    <img
      id={@id}
      phx-hook="CoverImage"
      src={@src}
      alt={@alt}
      class={@class}
      data-blurhash={@blurhash}
      data-canvas-id={"bh-#{@id}"}
      onerror={@onerror}
    />
    """
  end

  @doc """
  Cover card for a book or a series: the cover with its marks, title and
  subtitle underneath.

    * `badge` — ink sticker in the bottom-left corner (issue number, issue count)
    * `page_count` — small page tally in the bottom-right corner (books only)
    * `progress` — fraction read; draws a bar along the bottom edge and, at 1.0,
      the read mark
    * `read_mark` — `check` (a round green tick) or `stamp` (a tilted READ
      stamp). Leave it out and the card follows the signed-in user's setting,
      which the layout publishes as `data-read-mark` (see ink.css).
    * `type` — `:book` or `:series`, picks the placeholder icon
    * `stack` — more covers of the same series; they slide out from behind on
      hover and are only fetched then
    * `adult` — puts a round 18+ mark in the bottom-right corner
    * `library_kind` — `:comics` or `:books`, marked in the top-right corner.
      The mark shows only while the layout carries `data-mixed-kinds`: the
      Comics/Books switcher is on All and both kinds are shown (see ink.css).

  A card with a `select_id` gets a round "⋯" button over the cover's top-left
  corner, beside the link rather than in it, that opens the card menu
  (`StashixWeb.CardMenu`). It shows on hover or keyboard focus. With the
  user's `card_actions` setting on `hint` the layout hides it and adds the
  shared `#card-actions-hint` that the link is described by.
  """
  attr :navigate, :any, required: true
  attr :title, :string, required: true
  attr :cover_url, :string, default: nil
  attr :size, :string, default: nil
  attr :subtitle, :string, default: nil
  attr :badge, :string, default: nil
  attr :progress, :float, default: nil
  attr :read_mark, :string, default: nil, values: [nil, "check", "stamp"]
  attr :type, :atom, default: :book
  attr :page_count, :integer, default: nil
  attr :blurhash, :string, default: nil
  attr :stack, :list, default: [], doc: "up to two more cover URLs, fanned out behind the cover on hover"
  attr :library_kind, :atom, default: nil, values: [nil, :comics, :books]
  attr :adult, :boolean, default: false

  attr :scope, :string,
    default: nil,
    doc: "set when the same item can appear twice on a page, to keep element ids unique"

  attr :select_id, :string, default: nil, doc: "id the bulk selection (`StashixWeb.BulkSelect`) picks it by"
  attr :select_type, :string, default: nil, values: [nil, "book", "series"]
  attr :class, :string, default: ""

  def media_card(assigns) do
    assigns =
      assigns
      |> assign(
        :img_src,
        if(assigns.cover_url && assigns.size,
          do: StashixWeb.CoverUrl.put_query(assigns.cover_url, s: assigns.size),
          else: assigns.cover_url
        )
      )
      |> assign(:cover_id, "cover-#{:erlang.phash2({assigns.scope, assigns.navigate})}")
      |> assign(:read, is_number(assigns.progress) and assigns.progress >= 1.0)
      |> assign(:fallback_icon, if(assigns.type == :series, do: "lucide-book-copy", else: "lucide-book-open"))
      |> assign(:page_count_shown, assigns.type == :book and (assigns.page_count || 0) > 0)
      |> assign(:badge_said, badge_said?(assigns.badge, [assigns.title, assigns.subtitle]))

    ~H"""
    <%!-- The actions button sits beside the link, never inside it (ink.css) --%>
    <div class={["media-card-wrap relative block min-w-0", @class]}>
      <.link
        navigate={@navigate}
        data-read-mark={@read_mark}
        data-select-id={@select_id}
        data-select-type={@select_id && @select_type}
        aria-describedby={@select_id && "card-actions-hint"}
        class="media-card group relative block min-w-0"
      >
        <div class="relative">
          <span
            :for={{url, depth} <- @stack |> Enum.take(2) |> Enum.with_index(1) |> Enum.reverse()}
            class="media-card-fan"
            data-depth={depth}
            style={"--src: url('#{url}')"}
            aria-hidden="true"
          ></span>
          <div class="media-card-cover @container relative aspect-[2/3] rounded-md overflow-hidden bg-raised ring-1 ring-edge">
            <%!-- Ticked by the BulkSelect hook; shown only while picking (ink.css) --%>
            <.checkbox
              :if={@select_id}
              form=""
              class="media-card-tick absolute top-2 left-2 z-10 rounded-sm shadow-[0_1px_3px_rgb(0_0_0/0.45)]"
              tabindex="-1"
              aria-hidden="true"
            />
            <%= if @img_src do %>
              <.blurhash_image
                id={@cover_id}
                src={@img_src}
                alt=""
                blurhash={@blurhash}
                class="w-full h-full object-cover"
                onerror="this.style.display='none';this.nextElementSibling?.style.setProperty('display','flex')"
              />
              <div class="w-full h-full hidden items-center justify-center text-muted">
                <.icon name={@fallback_icon} class="w-8 h-8" />
              </div>
            <% else %>
              <div class="w-full h-full flex items-center justify-center text-muted">
                <.icon name={@fallback_icon} class="w-8 h-8" />
              </div>
            <% end %>

            <div
              :if={@read}
              class="read-mark-stamp absolute inset-0 bg-canvas/45 pointer-events-none"
              aria-hidden="true"
            >
            </div>
            <div class="absolute inset-x-0 bottom-0 h-14 bg-gradient-to-t from-gray-950/85 to-transparent pointer-events-none">
            </div>

            <%!-- Hidden when the title already says it ("#2 – Paper Moon") --%>
            <.sticker
              :if={@badge}
              size="xs"
              tilt={false}
              aria-hidden={@badge_said && "true"}
              class={[
                "absolute bottom-2 left-2 truncate",
                if(@adult, do: "max-w-[calc(100%-3rem)]", else: "max-w-[calc(100%-1rem)]")
              ]}
            >
              {@badge}
            </.sticker>
            <div class="absolute top-2 right-2 flex items-center gap-1">
              <.page_tally :if={@badge && @page_count_shown} count={@page_count} />
              <.kind_mark :if={@library_kind} kind={@library_kind} fit />
            </div>
            <div
              :if={@adult or (!@badge && @page_count_shown)}
              class={["absolute right-2 flex items-center gap-1", if(@adult, do: "bottom-1", else: "bottom-2")]}
            >
              <.page_tally :if={!@badge && @page_count_shown} count={@page_count} />
              <.adult_mark :if={@adult} />
            </div>

            <span
              :if={@read}
              class="read-mark-check absolute top-2 left-2 flex items-center justify-center w-6 h-6 rounded-full bg-green-500 text-white ring-2 ring-canvas/70 shadow-[0_2px_6px_rgb(0_0_0/0.6)]"
              title={gettext("Read")}
            >
              <.icon name="lucide-check" class="w-3.5 h-3.5 stroke-[3]" />
            </span>
            <span
              :if={@read}
              aria-hidden="true"
              class="read-mark-stamp read-stamp absolute top-[14%] left-1/2 px-2 pt-0.5 border-[3px] border-ink rounded-sm bg-canvas/60 text-ink font-display font-black uppercase text-xl leading-none"
            >
              {gettext("Read")}
            </span>

            <.progress_bar
              :if={@progress}
              value={@progress}
              rounded={false}
              track="bg-canvas/70"
              class="absolute bottom-0 inset-x-0 h-1"
            />
          </div>
        </div>
        <div class="pt-2 px-0.5">
          <p class="text-[13px] leading-snug font-semibold text-fg-soft group-hover:text-fg transition-colors line-clamp-2">
            {@title}
          </p>
          <p :if={@subtitle} class="mt-0.5 text-xs text-muted tabular-nums">{@subtitle}</p>
          <%!-- The marks on the cover are hidden from screen readers; say it once here --%>
          <span :if={@read} class="sr-only">{gettext("Read")}</span>
          <span :if={@progress && !@read && @progress > 0} class="sr-only">
            {gettext("%{percent}% read", percent: round(@progress * 100))}
          </span>
        </div>
      </.link>
      <%!-- Opens the card menu (CardMenu hook). Shows on hover or focus; the
           layout's data-card-actions="hint" swaps it for a keyboard hint. --%>
      <.icon_button
        :if={@select_id}
        type="button"
        icon="lucide-ellipsis"
        label={gettext("Actions for %{title}", title: @title)}
        aria-haspopup="menu"
        data-card-menu-button
        class="media-card-actions absolute top-1 left-1 z-20 !bg-raised/90 hover:!bg-raised ring-1 ring-edge shadow-[0_1px_3px_rgb(0_0_0/0.45)]"
      />
    </div>
    """
  end

  # Whether a card's sticker only repeats its title or subtitle.
  defp badge_said?(badge, texts) when is_binary(badge),
    do: Enum.any?(texts, &(is_binary(&1) and String.contains?(&1, badge)))

  defp badge_said?(_badge, _texts), do: false

  attr :count, :integer, required: true
  attr :class, :string, default: nil

  defp page_tally(assigns) do
    ~H"""
    <span
      class={[
        "flex items-center gap-0.5 px-1 rounded-sm bg-canvas/70 text-[10px] font-semibold text-fg-soft tabular-nums",
        @class
      ]}
      title={"#{@count} pages"}
    >
      <.icon name="lucide-sticky-note" class="w-2.5 h-2.5 shrink-0" />
      {@count}
    </span>
    """
  end

  @doc "Round 18+ sign for adult books and series: a red ring on a dark disc."
  attr :class, :any, default: nil

  def adult_mark(assigns) do
    ~H"""
    <span
      class={["inline-flex shrink-0 w-7 h-7 drop-shadow-[0_1px_3px_rgb(0_0_0/0.6)]", @class]}
      title={gettext("Adult content")}
    >
      <svg viewBox="0 0 28 28" class="w-full h-full" aria-hidden="true">
        <circle cx="14" cy="14" r="12.5" fill="rgb(0 0 0 / 0.65)" stroke="var(--color-red-600)" stroke-width="2" />
        <text
          x="12.5"
          y="14"
          dy="0.36em"
          text-anchor="middle"
          fill="white"
          font-family="system-ui, sans-serif"
          font-size="13"
          font-weight="800"
          letter-spacing="-0.6"
          phx-no-format
        >18</text>
        <text
          x="21.5"
          y="11"
          dy="0.36em"
          text-anchor="middle"
          fill="white"
          font-family="system-ui, sans-serif"
          font-size="8"
          font-weight="800"
          phx-no-format
        >+</text>
      </svg>
      <span class="sr-only">{gettext("Adult content")}</span>
    </span>
    """
  end

  @doc """
  Sticker naming a library's kind: comics in ink, books in the button violet.
  Hidden unless the layout carries `data-mixed-kinds` (see ink.css). `fit`
  drops the label, leaving the icon, when the enclosing `@container` is
  narrower than a card in a desktop grid.
  """
  attr :kind, :atom, required: true, values: [:comics, :books]
  attr :fit, :boolean, default: false
  attr :class, :any, default: nil

  def kind_mark(assigns) do
    ~H"""
    <span class={[
      "kind-mark items-center gap-1 h-5 px-1.5 rounded-sm font-display font-black uppercase text-[11px] tracking-wider leading-none shadow-[0_1px_4px_rgb(0_0_0/0.5)]",
      if(@kind == :books, do: "bg-violet-600 text-white", else: "bg-ink text-zinc-950"),
      @class
    ]}>
      <.icon name={if @kind == :books, do: "lucide-book-open-text", else: "lucide-book-image"} class="w-3 h-3 shrink-0" />
      <span class={@fit && "sr-only @[8.5rem]:not-sr-only"}>
        {if @kind == :books, do: gettext("Books"), else: gettext("Comics")}
      </span>
    </span>
    """
  end

  @doc "`media_card/1` for a series: years, issue count and the fanned stack of its next covers."
  attr :series, :map, required: true
  attr :size, :string, default: "m"
  attr :scope, :string, default: nil
  attr :subtitle, :string, default: nil, doc: "replaces the years"
  attr :badge, :string, default: nil, doc: "replaces the issue count"
  attr :novels, :boolean, default: false, doc: "count books rather than issues (prose libraries)"
  attr :class, :string, default: ""

  def series_card(assigns) do
    ~H"""
    <.media_card
      navigate={"/series/#{slug_param(@series)}"}
      title={@series.name}
      cover_url={StashixWeb.CoverUrl.series(@series)}
      size={@size}
      subtitle={@subtitle || Stashix.Formatters.series_years(@series)}
      badge={
        @badge ||
          (@series.issue_count && series_count_label(@series.issue_count, @novels))
      }
      type={:series}
      select_id={@series.id}
      select_type="series"
      blurhash={@series.cover_blurhash}
      stack={Enum.map(Map.get(@series, :stack_book_ids) || [], &"/api/books/#{&1}/cover?s=s")}
      library_kind={Stashix.Library.cached_library_kind(Map.get(@series, :library_id))}
      adult={Map.get(@series, :has_adult) == true or Map.get(@series, :adult) == true}
      scope={@scope}
      class={@class}
    />
    """
  end

  @doc "How many books a series holds: issues, or books in a prose library."
  def series_count_label(count, novels? \\ false)
  def series_count_label(count, true), do: ngettext("1 book", "%{count} books", count)
  def series_count_label(count, _), do: ngettext("1 issue", "%{count} issues", count)

  @doc """
  `media_card/1` for a book. `as={:issue}` puts the issue number in the title
  and on a sticker and names the series underneath; the default shows the
  year and the page count. `as={:novel}` is for prose: a book in a series
  gets "Book 3" on the sticker and the series underneath, a standalone one
  the year. `read` is the share of the book read so far, 0..1.
  """
  attr :book, :map, required: true
  attr :as, :atom, default: :book, values: [:book, :issue, :novel]
  attr :read, :float, default: nil
  attr :size, :string, default: "m"
  attr :scope, :string, default: nil
  attr :subtitle, :string, default: nil, doc: "replaces the series name or year"
  attr :class, :string, default: ""

  def book_card(assigns) do
    book = assigns.book
    issue? = assigns.as == :issue
    novel? = assigns.as == :novel
    series = if (issue? or novel?) and Ecto.assoc_loaded?(book.series), do: book.series
    year = book.year && to_string(book.year)

    number =
      cond do
        issue? -> Stashix.Formatters.book_number_label(book, book.series_volume_counts || %{})
        (novel? and series) && book.issue_number -> novel_number(book.issue_number)
        true -> nil
      end

    assigns =
      assign(assigns,
        title: if(number && issue?, do: "#{number} – #{book.title}", else: book.title),
        subtitle: assigns.subtitle || (series && series.name) || year,
        badge: number,
        progress: assigns.read,
        blurhash: Ecto.assoc_loaded?(book.cover) && book.cover && book.cover.blurhash
      )

    ~H"""
    <.media_card
      navigate={"/book/#{slug_param(@book)}"}
      title={@title}
      cover_url={StashixWeb.CoverUrl.book(@book)}
      size={@size}
      subtitle={@subtitle}
      badge={@badge}
      progress={@progress}
      page_count={if @as != :issue, do: @book.page_count}
      type={:book}
      select_id={@book.id}
      select_type="book"
      blurhash={@blurhash || nil}
      library_kind={Stashix.Library.cached_library_kind(Map.get(@book, :library_id))}
      adult={Stashix.Library.Book.adult?(@book)}
      scope={@scope}
      class={@class}
    />
    """
  end

  defp novel_number(n), do: gettext("Book %{number}", number: Stashix.Formatters.format_issue_number(n))

  @doc """
  Compact row for a book or series in a list: small cover, a line naming what
  it belongs to, the title, then either a progress bar or a line of detail.
  Takes a fraction of the height of a `media_card/1`.
  """
  attr :navigate, :string, required: true
  attr :title, :string, required: true
  attr :cover_url, :string, required: true
  attr :eyebrow, :string, default: nil
  attr :detail, :string, default: nil
  attr :progress, :float, default: nil
  attr :blurhash, :string, default: nil, doc: "the cover's blurhash, washed across the row behind it"
  attr :library_kind, :atom, default: nil, values: [nil, :comics, :books], doc: "see `kind_mark/1`"
  attr :class, :any, default: nil

  def media_row(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class={[
        "group relative isolate overflow-hidden flex items-center gap-3 min-w-0 p-2.5 rounded-md bg-fg/[0.03] ring-1 ring-edge hover:bg-fg/[0.07] hover:ring-ink/60 transition-colors",
        @class
      ]}
    >
      <canvas
        :if={@blurhash}
        id={"row-bh-#{:erlang.phash2(@navigate)}"}
        phx-hook="Blurhash"
        data-blurhash={@blurhash}
        width="32"
        height="48"
        class="absolute inset-0 -z-10 w-full h-full object-cover object-[50%_35%] saturate-150 opacity-80 group-hover:opacity-100 transition-opacity"
        aria-hidden="true"
      ></canvas>
      <div
        :if={@blurhash}
        data-tone={blurhash_tone(@blurhash)}
        class="row-scrim absolute inset-0 -z-10 pointer-events-none"
        aria-hidden="true"
      >
      </div>
      <div class="w-12 aspect-[2/3] flex-shrink-0 rounded-sm overflow-hidden bg-raised">
        <img
          src={StashixWeb.CoverUrl.put_query(@cover_url, s: "s")}
          alt=""
          loading="lazy"
          class="w-full h-full object-cover"
          onerror="this.style.display='none'"
        />
      </div>
      <div class="flex-1 min-w-0">
        <.eyebrow :if={@eyebrow} size="sm" class="truncate mb-0.5">{@eyebrow}</.eyebrow>
        <p class="text-sm font-semibold leading-snug text-fg group-hover:text-fg line-clamp-2">{@title}</p>
        <div :if={@progress} class="flex items-center gap-2 mt-1.5">
          <.progress_bar value={@progress} class="flex-1 h-1" />
          <span class="text-[10px] font-semibold text-muted tabular-nums">{round(min(@progress, 1.0) * 100)}%</span>
        </div>
        <p :if={!@progress && @detail} class="mt-0.5 text-xs text-muted tabular-nums">{@detail}</p>
      </div>
      <.kind_mark :if={@library_kind} kind={@library_kind} class="self-start flex-shrink-0" />
    </.link>
    """
  end

  @base83 ~c"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~"
          |> Enum.with_index()
          |> Map.new()

  # "light" or "dark" from the cover's average colour, which a blurhash keeps
  # in characters 2–5. The cut-off is mid-grey in relative luminance.
  defp blurhash_tone(<<_::binary-size(2), dc::binary-size(4), _::binary>>) do
    value = dc |> String.to_charlist() |> Enum.reduce(0, &(&2 * 83 + Map.get(@base83, &1, 0)))

    luminance =
      [{div(value, 65_536), 0.2126}, {rem(div(value, 256), 256), 0.7152}, {rem(value, 256), 0.0722}]
      |> Enum.map(fn {c, weight} -> weight * srgb_to_linear(c) end)
      |> Enum.sum()

    if luminance > 0.18, do: "light", else: "dark"
  end

  defp blurhash_tone(_), do: "dark"

  defp srgb_to_linear(c) do
    f = c / 255
    if f <= 0.04045, do: f / 12.92, else: :math.pow((f + 0.055) / 1.055, 2.4)
  end

  @doc "`media_row/1` for a book; `read` is the share of the book read so far, 0..1."
  attr :book, :map, required: true
  attr :read, :float, default: nil
  attr :class, :any, default: nil

  def book_row(assigns) do
    book = assigns.book
    series = if Ecto.assoc_loaded?(book.series), do: book.series

    assigns =
      assign(assigns,
        title: if(book.issue_number, do: "##{book.issue_number} – #{book.title}", else: book.title),
        eyebrow: series && series.name,
        detail:
          [book.year, book.page_count && book.page_count > 0 && ngettext("1 page", "%{count} pages", book.page_count)]
          |> Enum.filter(& &1)
          |> Enum.join(" · "),
        progress: assigns.read,
        blurhash: Ecto.assoc_loaded?(book.cover) && book.cover && book.cover.blurhash
      )

    ~H"""
    <.media_row
      navigate={"/book/#{slug_param(@book)}"}
      title={@title}
      cover_url={StashixWeb.CoverUrl.book(@book)}
      eyebrow={@eyebrow}
      detail={@detail}
      progress={@progress}
      blurhash={@blurhash || nil}
      library_kind={Stashix.Library.cached_library_kind(Map.get(@book, :library_id))}
      class={@class}
    />
    """
  end

  @doc "Admin ⋮ menu for a library: scan, force rescan, settings. Events are handled by `StashixWeb.Live.Hooks`."
  attr :id, :string, required: true
  attr :library_id, :string, required: true
  attr :class, :any, default: nil

  def library_menu(assigns) do
    ~H"""
    <.ink_menu id={@id} class={@class}>
      <:trigger
        label={gettext("Library actions")}
        class="p-1 text-fg/30 hover:text-ink transition-colors"
      >
        <.icon name="lucide-ellipsis-vertical" class="w-3.5 h-3.5" />
      </:trigger>
      <.menu_item icon="lucide-refresh-cw" phx-click={JS.push("sidebar_scan", value: %{id: @library_id})}>
        {gettext("Scan for new files")}
      </.menu_item>
      <.menu_item icon="lucide-rotate-ccw" phx-click={JS.push("sidebar_force_scan", value: %{id: @library_id})}>
        {gettext("Force rescan")}
      </.menu_item>
      <.menu_separator />
      <.menu_item icon="lucide-settings" navigate="/admin/libraries">{gettext("Settings")}</.menu_item>
    </.ink_menu>
    """
  end

  # ---------------------------------------------------------------------------
  # Browse / list-page shared components
  # ---------------------------------------------------------------------------

  @doc """
  Control row above a browse grid: library filter pills on the left (only
  with more than one library to pick from), sort on the right.
  """
  attr :libraries, :list, default: []
  attr :library_id, :string, default: nil
  attr :sort_options, :list, required: true
  attr :sort, :string, required: true

  def browse_toolbar(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center justify-between gap-x-4 gap-y-3 pb-4 border-b border-fg/15">
      <div class="flex flex-wrap items-center gap-1.5">
        <.library_filter :if={length(@libraries) > 1} libraries={@libraries} selected_id={@library_id} />
      </div>
      <.sort_select options={@sort_options} selected={@sort} class="ml-auto" />
    </div>
    """
  end

  attr :libraries, :list, required: true
  attr :selected_id, :string, default: nil
  attr :event, :string, default: "filter_library"

  def library_filter(assigns) do
    ~H"""
    <.pill tag="button" type="button" active={is_nil(@selected_id)} phx-click={@event} phx-value-id="">
      {gettext("All libraries")}
    </.pill>
    <.pill
      :for={lib <- @libraries}
      tag="button"
      type="button"
      active={@selected_id == lib.id}
      phx-click={@event}
      phx-value-id={lib.id}
    >
      {lib.name}
    </.pill>
    """
  end

  @doc "Options for `sort_select/1`: `:titles` for series and books, `:issues` adds the issue number."
  def sort_options(:titles) do
    [
      {gettext("A → Z"), "title_asc"},
      {gettext("Z → A"), "title_desc"},
      {gettext("Year ↑"), "year_asc"},
      {gettext("Year ↓"), "year_desc"},
      {gettext("Date Added ↓"), "added_desc"},
      {gettext("Date Added ↑"), "added_asc"}
    ]
  end

  def sort_options(:books) do
    {by_title, rest} = Enum.split(sort_options(:titles), 2)
    by_title ++ [{gettext("Author A → Z"), "author_asc"}] ++ rest
  end

  def sort_options(:issues) do
    {by_title, rest} = Enum.split(sort_options(:titles), 2)
    by_title ++ [{gettext("Issue # ↑"), "issue_asc"}, {gettext("Issue # ↓"), "issue_desc"}] ++ rest
  end

  attr :id, :string, default: "sort-select"
  attr :options, :list, required: true
  attr :selected, :string, required: true
  attr :event, :string, default: "sort"
  attr :class, :string, default: nil

  def sort_select(assigns) do
    ~H"""
    <form id={@id} phx-change={@event} class={@class}>
      <.ink_select id={"#{@id}-input"} name="value" label={gettext("Sort")} value={@selected} options={@options} />
    </form>
    """
  end

  # ---------------------------------------------------------------------------

  attr :id, :string, default: nil
  attr :page, :integer, required: true
  attr :total_pages, :integer, required: true
  attr :on_page, :string, default: "goto_page"
  attr :scroll_to, :string, default: nil

  def pagination(assigns) do
    assigns =
      assigns
      |> assign(:pages, pagination_pages(assigns.page, assigns.total_pages, 11))
      |> assign(:mobile_pages, pagination_pages(assigns.page, assigns.total_pages, 5))

    ~H"""
    <nav :if={@total_pages > 1} id={@id} aria-label={gettext("Pages")} class="flex items-center justify-center gap-1">
      <.page_step
        icon="lucide-chevron-first"
        label={gettext("First page")}
        disabled={@page == 1}
        click={page_click(@on_page, 1, @scroll_to)}
      />
      <.page_step
        icon="lucide-chevron-left"
        label={gettext("Previous page")}
        disabled={@page == 1}
        click={page_click(@on_page, @page - 1, @scroll_to)}
      />

      <button
        :for={p <- @pages}
        type="button"
        phx-click={page_click(@on_page, p, @scroll_to)}
        aria-label={gettext("Page %{number}", number: p)}
        aria-current={p == @page && "page"}
        class={[
          "h-9 min-w-9 px-1.5 items-center justify-center rounded-sm font-display font-black text-xl leading-none tabular-nums transition-colors",
          if(p in @mobile_pages, do: "flex", else: "hidden sm:flex"),
          if(p == @page,
            do: "sticker bg-ink text-zinc-950",
            else: "text-muted hover:text-fg hover:bg-fg/10"
          )
        ]}
      >
        {p}
      </button>

      <.page_step
        icon="lucide-chevron-right"
        label={gettext("Next page")}
        disabled={@page == @total_pages}
        click={page_click(@on_page, @page + 1, @scroll_to)}
      />
      <.page_step
        icon="lucide-chevron-last"
        label={gettext("Last page")}
        disabled={@page == @total_pages}
        click={page_click(@on_page, @total_pages, @scroll_to)}
      />
    </nav>
    """
  end

  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :disabled, :boolean, required: true
  attr :click, JS, required: true

  defp page_step(assigns) do
    ~H"""
    <button
      type="button"
      phx-click={@click}
      disabled={@disabled}
      aria-label={@label}
      class="flex items-center justify-center w-9 h-9 rounded-sm text-muted hover:text-fg hover:bg-fg/10 disabled:opacity-25 disabled:pointer-events-none transition-colors"
    >
      <.icon name={@icon} class="w-4 h-4" />
    </button>
    """
  end

  defp page_click(event, page, nil), do: JS.push(event, value: %{"page" => to_string(page)})

  defp page_click(event, page, scroll_to) do
    JS.push(event, value: %{"page" => to_string(page)})
    |> JS.dispatch("stashix:scroll-to", detail: %{id: scroll_to})
  end

  # A window of `size` pages centred on `current`, clamped to 1..total.
  defp pagination_pages(_current, total, size) when total <= size, do: Enum.to_list(1..total)

  defp pagination_pages(current, total, size) do
    start = max(1, min(current - div(size, 2), total - size + 1))
    Enum.to_list(start..(start + size - 1))
  end
end
