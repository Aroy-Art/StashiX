# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.ShareLive do
  @moduledoc """
  What a share link opens (see `Stashix.Shares`): the cover and title of the
  book or series, a Read button into the guest reader (through
  `StashixWeb.ShareController.open/2`), and, when the link allows it, the
  files to download. No account needed.
  """
  use StashixWeb, :live_view

  import StashixWeb.AuthComponents

  alias Stashix.Shares

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    {share, content} =
      case Shares.fetch(token) do
        {:ok, share, content} -> {share, content}
        :error -> {nil, nil}
      end

    {:ok,
     assign(socket,
       page_title: if(content, do: content.title, else: gettext("Link expired")),
       share: share,
       content: content,
       token: token
     ), layout: false}
  end

  @impl true
  def render(%{share: nil} = assigns) do
    ~H"""
    <.cover_page heading={gettext("Link expired")} issue="#0">
      <p class="text-sm text-fg-soft">
        {gettext("This share link has expired or was revoked. Ask whoever sent it for a new one.")}
      </p>
    </.cover_page>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        books: assigns.content.files |> Enum.chunk_by(& &1.book_id) |> Enum.map(&{hd(&1).book, &1}),
        total_size: assigns.content.files |> Enum.map(& &1.file_size) |> Enum.sum()
      )

    ~H"""
    <.cover_page heading={@content.title} issue="#1" tagline={gettext("Shared with you")}>
      <div class="flex gap-4 sm:gap-5">
        <img
          :if={@content.cover_path}
          src={~p"/share/#{@token}/cover?s=m"}
          alt=""
          class="w-24 sm:w-28 shrink-0 self-start rounded-sm ring-1 ring-edge"
        />
        <div class="min-w-0 space-y-1.5 text-sm">
          <p :if={@content.subtitle} class="text-fg-soft">{@content.subtitle}</p>
          <p :if={@content.kind == :series} class="text-fg-soft">
            {ngettext("1 book", "%{count} books", length(@books))}
          </p>
          <p :if={@content.year} class="text-muted">{@content.year}</p>
          <p class="text-muted">
            {gettext("Shared by %{name}", name: @share.user.display_name || @share.user.username)}
          </p>
          <p class="text-muted">
            {gettext("Link expires")}
            <.local_time id="share-expires" value={@share.expires_at} format="datetime" />
          </p>
        </div>
      </div>

      <p :if={@content.books == []} class="mt-6 text-sm text-muted">{gettext("Nothing to read here.")}</p>

      <%!-- One book: read it; downloads, when the link offers them, below. --%>
      <div :if={@content.kind == :book and @content.books != []} class="mt-6 space-y-3">
        <.ink_button href={~p"/share/#{@token}/open/#{hd(@content.books).id}"} class="w-full">
          <.icon name="lucide-book-open" class="w-4 h-4" /> {gettext("Read")}
        </.ink_button>
        <div :if={@content.downloadable} class="flex flex-wrap gap-2">
          <.ink_button
            :for={file <- @content.files}
            variant="ghost"
            size="md"
            href={~p"/share/#{@token}/files/#{file.id}"}
            download
            class="flex-1 gap-2"
          >
            <.icon name="lucide-download" class="w-4 h-4" />
            {String.upcase(to_string(file.format))}
            <span :if={file.file_size > 0} class="font-sans font-normal normal-case tracking-normal text-xs opacity-80">
              {Format.file_size(file.file_size)}
            </span>
          </.ink_button>
        </div>
      </div>

      <%!-- A series: start reading, or pick a book; everything as one ZIP when allowed. --%>
      <div :if={@content.kind == :series and @content.books != []} class="mt-6 space-y-4">
        <div class="flex flex-wrap gap-2">
          <.ink_button href={~p"/share/#{@token}/open/#{hd(@content.books).id}"} class="flex-1">
            <.icon name="lucide-book-open" class="w-4 h-4" /> {gettext("Start reading")}
          </.ink_button>
          <.ink_button
            :if={@content.downloadable}
            variant="ghost"
            href={~p"/share/#{@token}/download"}
            download
            class="gap-2"
          >
            <.icon name="lucide-file-archive" class="w-4 h-4" />
            {gettext("Download all")}
            <span :if={@total_size > 0} class="font-sans font-normal normal-case tracking-normal text-xs opacity-80">
              {Format.file_size(@total_size)}
            </span>
          </.ink_button>
        </div>

        <ul class="divide-y divide-fg/10 border-y border-fg/10 max-h-[50dvh] overflow-y-auto">
          <li :for={{book, files} <- @books} class="flex items-center justify-between gap-3 py-2">
            <a
              href={~p"/share/#{@token}/open/#{book.id}"}
              class="min-w-0 flex items-center gap-2 text-sm text-fg-soft hover:text-fg transition-colors"
            >
              <.icon name="lucide-book-open" class="w-4 h-4 shrink-0 text-muted" />
              <span class="truncate">{book.title}</span>
            </a>
            <span :if={@content.downloadable} class="flex shrink-0 gap-1.5">
              <a
                :for={file <- files}
                href={~p"/share/#{@token}/files/#{file.id}"}
                download
                aria-label={
                  gettext("Download %{title} as %{format}",
                    title: book.title,
                    format: String.upcase(to_string(file.format))
                  )
                }
                class="px-2.5 py-1 text-xs font-semibold rounded-full border border-edge text-fg-soft hover:border-edge-hover hover:text-fg transition-colors"
              >
                {String.upcase(to_string(file.format))}
              </a>
            </span>
          </li>
        </ul>
      </div>
    </.cover_page>
    """
  end
end
