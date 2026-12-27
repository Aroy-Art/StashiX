# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.Live.ReaderAnnotations do
  @moduledoc """
  Highlights, notes and bookmarks in the readers (`StashixWeb.TextReaderLive`,
  `StashixWeb.ReaderLive`): the events both share and the Notes list.

  The reader's hook draws the annotations and reports new ones; this keeps
  the list (`:annotations`) and tells the hook what changed:

    * `"annotations:all"` — `%{items: [...]}`, once the book is open
    * `"annotations:put"` — `%{item: ...}`, added or recoloured
    * `"annotations:remove"` — `%{id: ...}`

  Each item is `%{id, kind, color, locator, note}`. The reader turns hook
  params into a locator itself (`locator_fun`), since only it knows its
  format.

  `:editing_note` is the annotation whose note is open for editing in the
  list.
  """
  use StashixWeb, :html

  import Phoenix.LiveView, only: [push_event: 3]

  alias Stashix.Annotations
  alias Stashix.Library.Annotation

  @colors Annotation.colors()

  @doc "The annotation assigns, for mount."
  def init(socket) do
    %{current_user: user, book: book} = socket.assigns
    # A share link's guest (no id) has none and makes none.
    annotations = if user.id, do: Annotations.list(user.id, book.id), else: []
    assign(socket, annotations: annotations, editing_note: nil)
  end

  @doc "Sends every annotation to the hook (once it has the book open)."
  def push_all(socket),
    do: push_event(socket, "annotations:all", %{items: Enum.map(socket.assigns.annotations, &item/1)})

  @doc "The shape the hooks draw from."
  def item(%Annotation{} = a), do: %{id: a.id, kind: a.kind, color: a.color, locator: a.locator, note: a.note}

  @doc """
  Handles an annotation event, or returns `:unhandled`. `locator_fun`
  builds the locator from the hook's params; `book_file` is what is read
  (image regions crop their preview from it).
  """
  def handle_event("annotate", params, socket, locator_fun, book_file) do
    %{access: access, current_user: user, book: book} = socket.assigns

    attrs = %{
      "kind" => params["kind"],
      "color" => if(params["kind"] == "highlight", do: params["color"] || "yellow"),
      "locator" => locator_fun.(params),
      "progression" => params["fraction"],
      "text" => params["text"],
      "note" => params["note"]
    }

    case Annotations.create(access, user.id, book, attrs, book_file) do
      {:ok, a} ->
        socket = assign(socket, annotations: sort(socket.assigns.annotations ++ [a]))
        socket = if params["edit"] == true, do: open_note(socket, a.id), else: socket
        {:reply, %{item: item(a)}, push_event(socket, "annotations:put", %{item: item(a)})}

      _ ->
        {:reply, %{error: true}, socket}
    end
  end

  def handle_event("annotation_color", %{"id" => id, "color" => color}, socket, _locator_fun, _book_file)
      when color in @colors do
    save(socket, id, %{"color" => color})
  end

  def handle_event("annotation_edit", %{"id" => id}, socket, _locator_fun, _book_file),
    do: {:noreply, open_note(socket, id)}

  def handle_event("annotation_note", %{"annotation" => id, "note" => note}, socket, _locator_fun, _book_file) do
    {:noreply, socket} = save(socket, id, %{"note" => note})
    {:noreply, assign(socket, :editing_note, nil)}
  end

  def handle_event("annotation_cancel", _params, socket, _locator_fun, _book_file),
    do: {:noreply, assign(socket, :editing_note, nil)}

  def handle_event("annotation_delete", %{"id" => id}, socket, _locator_fun, _book_file) do
    case Annotations.delete(socket.assigns.current_user.id, id) do
      {:ok, a} ->
        {:noreply,
         socket
         |> assign(annotations: Enum.reject(socket.assigns.annotations, &(&1.id == a.id)))
         |> push_event("annotations:remove", %{id: a.id})}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event(_event, _params, _socket, _locator_fun, _book_file), do: :unhandled

  defp save(socket, id, params) do
    case Annotations.update(socket.assigns.current_user.id, id, params) do
      {:ok, a} ->
        list = Enum.map(socket.assigns.annotations, &if(&1.id == a.id, do: a, else: &1))
        {:noreply, socket |> assign(:annotations, list) |> push_event("annotations:put", %{item: item(a)})}

      _ ->
        {:noreply, socket}
    end
  end

  # Opens the Notes panel on the annotation, its note ready to write.
  defp open_note(socket, id), do: assign(socket, editing_note: id, panel: "notes", overlay_visible: true)

  defp sort(list), do: Enum.sort_by(list, &{&1.progression, &1.inserted_at})

  @doc "Bookmarks among `annotations`."
  def bookmarks(annotations), do: Enum.filter(annotations, &(&1.kind == :bookmark))

  ## The Notes list

  attr :annotations, :list, required: true
  attr :editing_note, :string, default: nil
  attr :book, :map, required: true
  attr :outline, :list, default: nil

  @doc """
  The Notes tab: every highlight, note and bookmark in book order. Tapping
  one jumps to it (`"annotation_goto"`, the reader's own event); notes are
  written inline.
  """
  def notes_list(assigns) do
    ~H"""
    <div class="flex-1 min-h-0 flex flex-col">
      <%= if @annotations == [] do %>
        <p class="px-4 py-3 text-sm text-muted">
          {gettext("No highlights, notes or bookmarks yet.")}
        </p>
      <% else %>
        <ol id="reader-notes" class="flex-1 overflow-y-auto overscroll-contain py-1">
          <li :for={a <- @annotations} id={"note-#{a.id}"} class="group relative border-b border-fg/5">
            <button
              phx-click="annotation_goto"
              phx-value-id={a.id}
              class="w-full flex gap-3 px-4 pt-2.5 pb-1 text-left hover:bg-fg/5 transition-colors"
            >
              <span class={["mt-1 w-1 self-stretch rounded-full flex-shrink-0", swatch_class(a)]} aria-hidden="true"></span>
              <span class="flex-1 min-w-0">
                <span class="flex items-center gap-1.5 text-[11px] uppercase tracking-[0.14em] text-muted">
                  <.icon name={kind_icon(a.kind)} class="w-3 h-3" />
                  {where_label(a)}
                </span>
                <img
                  :if={a.preview}
                  src={~p"/api/annotations/#{a.id}/preview"}
                  alt=""
                  loading="lazy"
                  class="mt-1.5 max-h-28 rounded-sm ring-1 ring-fg/10"
                />
                <span :if={a.text} class="mt-1 block text-sm text-fg-soft line-clamp-4">{a.text}</span>
                <span
                  :if={a.note && a.kind == :bookmark && @editing_note != a.id}
                  class="mt-1 block text-sm font-semibold text-fg break-words"
                >
                  {a.note}
                </span>
                <span
                  :if={a.note && a.kind != :bookmark && @editing_note != a.id}
                  class="mt-1 block text-sm text-fg whitespace-pre-line"
                >
                  {a.note}
                </span>
              </span>
            </button>

            <form
              :if={@editing_note == a.id}
              id={"note-form-#{a.id}"}
              phx-submit="annotation_note"
              class="px-4 pb-2.5 pl-8"
            >
              <input type="hidden" name="annotation" value={a.id} />
              <input
                :if={a.kind == :bookmark}
                type="text"
                name="note"
                value={a.note}
                maxlength="200"
                autofocus
                placeholder={gettext("Name this bookmark")}
                aria-label={gettext("Bookmark name")}
                class="w-full mt-1 px-2.5 py-1.5 rounded-md bg-fg/5 ring-1 ring-fg/15 text-sm text-fg placeholder:text-muted focus:outline-none focus:ring-ink"
              />
              <textarea
                :if={a.kind != :bookmark}
                name="note"
                rows="3"
                autofocus
                placeholder={gettext("Write a note")}
                class="w-full mt-1 px-2.5 py-2 rounded-md bg-fg/5 ring-1 ring-fg/15 text-sm text-fg placeholder:text-muted focus:outline-none focus:ring-ink"
              >{a.note}</textarea>
              <div class="mt-1.5 flex justify-end gap-2">
                <button
                  type="button"
                  phx-click="annotation_cancel"
                  class="px-2.5 h-7 rounded-md text-xs text-muted hover:text-fg"
                >
                  {gettext("Cancel")}
                </button>
                <button type="submit" class="px-2.5 h-7 rounded-md bg-ink text-zinc-950 text-xs font-semibold">
                  {gettext("Save")}
                </button>
              </div>
            </form>

            <div :if={@editing_note != a.id} class="flex items-center gap-1 px-4 pb-2 pl-8">
              <button
                :for={color <- Annotation.colors()}
                :if={a.kind != :bookmark}
                phx-click="annotation_color"
                phx-value-id={a.id}
                phx-value-color={color}
                title={color_label(color)}
                aria-label={color_label(color)}
                class={[
                  "w-4 h-4 rounded-full ring-offset-1 ring-offset-zinc-950",
                  color_bg(color),
                  a.color == color && "ring-2 ring-fg"
                ]}
              />
              <button
                phx-click="annotation_edit"
                phx-value-id={a.id}
                class={[
                  "inline-flex items-center gap-1 px-1.5 h-6 rounded text-xs text-muted hover:text-fg hover:bg-fg/10",
                  a.kind == :bookmark && "-ml-1.5",
                  a.kind != :bookmark && "ml-2"
                ]}
              >
                <.icon name="lucide-pencil" class="w-3 h-3" /> {edit_label(a)}
              </button>
              <button
                phx-click="annotation_delete"
                phx-value-id={a.id}
                data-confirm={a.note && a.kind != :bookmark && gettext("Delete this note?")}
                title={gettext("Delete")}
                aria-label={gettext("Delete")}
                class="ml-auto p-1 rounded text-muted hover:text-red-400 hover:bg-fg/10"
              >
                <.icon name="lucide-trash" class="w-3.5 h-3.5" />
              </button>
            </div>
          </li>
        </ol>
      <% end %>
      <div class="flex items-center gap-2 px-4 py-2 border-t border-fg/10 text-xs text-muted">
        <span>{ngettext("1 entry", "%{count} entries", length(@annotations))}</span>
        <span class="ml-auto">{gettext("Export")}</span>
        <a href={~p"/api/books/#{@book.id}/annotations/export?format=md"} class="text-fg-soft hover:text-fg underline">
          Markdown
        </a>
        <a href={~p"/api/books/#{@book.id}/annotations/export?format=json"} class="text-fg-soft hover:text-fg underline">
          JSON
        </a>
      </div>
    </div>
    """
  end

  @doc """
  A book's annotations outside the reader (book page, `/notes`): each opens
  the reader there (`?at=`).
  """
  attr :book, :map, required: true
  attr :annotations, :list, required: true
  attr :class, :any, default: nil

  def annotation_list(assigns) do
    ~H"""
    <ol class={["divide-y divide-fg/10 border-y border-fg/10", @class]}>
      <%!-- The row is one link to the reader (stretched over it from the
           label); a picture sits above it and opens in a lightbox. Picture
           and words wrap: a tall, narrow picture keeps the words beside it,
           a wide one pushes them under. --%>
      <li
        :for={a <- @annotations}
        id={"annotation-#{a.id}"}
        class="relative flex gap-3 py-3 px-1 hover:bg-fg/5 transition-colors"
      >
        <span class={["w-1 self-stretch rounded-full flex-shrink-0", swatch_class(a)]} aria-hidden="true"></span>
        <div class="flex-1 min-w-0">
          <.link
            navigate={~p"/read/#{@book}?#{[at: a.id]}"}
            class="block text-[11px] uppercase tracking-[0.14em] text-muted after:absolute after:inset-0"
          >
            {where_label(a)}
          </.link>
          <div class={[a.preview && "mt-1.5 flex flex-wrap items-start gap-x-4 gap-y-2"]}>
            <button
              :if={a.preview}
              type="button"
              phx-click={show_lightbox("annotation-#{a.id}-lightbox")}
              class="relative z-10 max-w-full cursor-zoom-in rounded-sm focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ink"
              aria-label={gettext("View the marked area full screen")}
            >
              <img
                src={~p"/api/annotations/#{a.id}/preview"}
                alt=""
                loading="lazy"
                class="max-h-40 max-w-full rounded-sm ring-1 ring-fg/10"
              />
            </button>
            <div :if={a.text || a.note || a.kind == :bookmark} class="flex-1 min-w-48">
              <span :if={a.text} class="mt-1 block text-[15px] text-fg-soft leading-6 line-clamp-4">{a.text}</span>
              <span :if={a.note && a.kind != :bookmark} class="mt-1 block text-sm text-fg whitespace-pre-line">
                {a.note}
              </span>
              <span
                :if={a.kind == :bookmark}
                class={[
                  "mt-1 flex items-center gap-1 text-sm",
                  if(a.note, do: "font-semibold text-fg", else: "text-fg-soft")
                ]}
              >
                <.icon name="lucide-bookmark" class="w-3.5 h-3.5 flex-shrink-0" />
                <span class="min-w-0 break-words">{a.note || gettext("Bookmark")}</span>
              </span>
            </div>
          </div>
        </div>

        <.lightbox
          :if={a.preview}
          id={"annotation-#{a.id}-lightbox"}
          src={~p"/api/annotations/#{a.id}/region"}
          label={gettext("Marked area")}
        />
      </li>
    </ol>
    """
  end

  @doc """
  Square marks on the reader's page slider where the bookmarks (ink) and
  notes (light: notes, and highlights with a note) are. Put it, with the
  slider, in a `relative` box. A mark on a page sits at that page; one in
  reflowing text (EPUB) at its progression. Bookmarks are drawn over
  notes, and the marks let clicks through to the slider.
  """
  attr :annotations, :list, required: true
  attr :page_count, :integer, required: true

  def slider_marks(assigns) do
    assigns =
      assign(assigns,
        marks:
          for(
            a <- Enum.sort_by(assigns.annotations, &(&1.kind == :bookmark)),
            marked?(a),
            at = mark_position(a, assigns.page_count),
            do: {a, at}
          )
      )

    ~H"""
    <div :if={@marks != []} id="slider-marks" class="pointer-events-none absolute inset-0" aria-hidden="true">
      <span
        :for={{a, at} <- @marks}
        id={"slider-mark-#{a.id}"}
        data-kind={if a.kind == :bookmark, do: "bookmark", else: "note"}
        data-at={at}
        class={[
          "absolute top-1/2 size-1.5 -translate-x-1/2 -translate-y-1/2 ring-1 ring-black/50",
          if(a.kind == :bookmark, do: "bg-ink", else: "bg-white")
        ]}
        style={"left: calc(5px + (100% - 10px) * #{at})"}
      ></span>
    </div>
    """
  end

  defp marked?(%{kind: kind}) when kind in [:bookmark, :note], do: true
  defp marked?(%{kind: :highlight, note: note}), do: is_binary(note)
  defp marked?(_), do: false

  # 0..1 along the slider; the slider's handle is 10px wide, hence the
  # inset in the style above.
  defp mark_position(%{locator: %{"page" => page}}, count) when is_integer(page) and count > 1,
    do: Float.round(min(page, count - 1) / (count - 1), 4)

  defp mark_position(%{locator: %{"page" => page}}, _count) when is_integer(page), do: 0.0
  defp mark_position(%{progression: p}, _count) when is_number(p), do: Float.round(p * 1.0, 4)
  defp mark_position(_a, _count), do: nil

  defp edit_label(%{kind: :bookmark, note: nil}), do: gettext("Name")
  defp edit_label(%{kind: :bookmark}), do: gettext("Rename")
  defp edit_label(%{note: nil}), do: gettext("Note")
  defp edit_label(_), do: gettext("Edit note")

  @doc "Tailwind background of a highlight colour."
  def color_bg("green"), do: "bg-green-400"
  def color_bg("blue"), do: "bg-sky-400"
  def color_bg("pink"), do: "bg-pink-400"
  def color_bg(_yellow), do: "bg-yellow-300"

  defp swatch_class(%{kind: :highlight, color: color}), do: color_bg(color)
  defp swatch_class(%{kind: :bookmark}), do: "bg-ink"
  defp swatch_class(_note), do: "bg-fg/30"

  def color_label("green"), do: gettext("Green")
  def color_label("blue"), do: gettext("Blue")
  def color_label("pink"), do: gettext("Pink")
  def color_label(_yellow), do: gettext("Yellow")

  defp kind_icon(:bookmark), do: "lucide-bookmark"
  defp kind_icon(:note), do: "lucide-sticky-note"
  defp kind_icon(_highlight), do: "lucide-highlighter"

  @doc "Where an annotation is: its page, or how far through the book."
  def where_label(%{locator: %{"page" => page}}) when is_integer(page), do: gettext("Page %{page}", page: page + 1)
  def where_label(%{progression: p}), do: "#{round(p * 100)}%"
end
