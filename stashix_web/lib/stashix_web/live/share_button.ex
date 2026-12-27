# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.ShareButton do
  @moduledoc """
  The Share button on book and series pages: a dialog that makes a share link
  (see `Stashix.Shares`) ending on a picked day, 14 days away unless changed,
  with or without downloads, and copies a new link to the clipboard. It lists
  the user's links to the item that are still good, to copy, turn downloads on
  or off, or revoke. Pages show it only to users who may share the item.

      <.live_component module={StashixWeb.ShareButton} id="share-button"
        item={@book} title={@book.title}
        current_user={@current_user} access={@access}
        base_url={@base_url} utc_offset={@utc_offset} />

  `item` is a book or a series. `base_url` is the scheme and host the page was
  opened on, for the links; `utc_offset` the browser's offset from UTC in
  minutes, so the link ends with the picked day where the user is. Sits in an
  `action_bar/1`.
  """
  use StashixWeb, :live_component

  alias Phoenix.LiveView.JS
  alias Stashix.Shares

  @impl true
  def mount(socket), do: {:ok, assign(socket, open: false, shares: [])}

  @impl true
  def update(assigns, socket), do: {:ok, assign(socket, assigns)}

  @impl true
  def handle_event("open", _params, socket), do: {:noreply, socket |> assign(open: true) |> load()}

  def handle_event("close", _params, socket), do: {:noreply, assign(socket, open: false)}

  def handle_event("create", params, socket) do
    %{current_user: user, access: access, item: item} = socket.assigns

    opts = [utc_offset: socket.assigns.utc_offset, allow_download: params["allow_download"] == "true"]

    with {:ok, expires_on} <- Date.from_iso8601(params["expires_on"] || ""),
         {:ok, share} <- Shares.create(user, access, item, [expires_on: expires_on] ++ opts) do
      # The new link's copy button copies it to the clipboard right away.
      {:noreply, socket |> load() |> push_event("copy", %{id: "#{socket.assigns.id}-copy-#{share.id}"})}
    else
      _ -> {:noreply, socket |> assign(open: false) |> put_flash(:error, gettext("Could not create the link"))}
    end
  end

  def handle_event("set_download", %{"id" => id, "allow" => allow}, socket) do
    case Shares.set_allow_download(socket.assigns.current_user, id, allow == "true") do
      {:ok, _} -> {:noreply, load(socket)}
      {:error, _} -> {:noreply, socket |> load() |> put_flash(:error, gettext("Could not change the link"))}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    Shares.revoke(socket.assigns.current_user, id)
    {:noreply, load(socket)}
  end

  defp load(socket),
    do: assign(socket, shares: Shares.list_for(socket.assigns.current_user, socket.assigns.item))

  defp link_url(base_url, share), do: base_url <> ~p"/share/#{Shares.token(share)}"

  @impl true
  def render(assigns) do
    today = Shares.local_today(assigns.utc_offset)

    assigns =
      assign(assigns,
        default: Date.add(today, Shares.default_days()),
        min: Date.add(today, 1),
        max: Date.add(today, Shares.max_days()),
        can_download: Shares.can_share_downloads?(assigns.access, assigns.item)
      )

    ~H"""
    <div id={@id} class="self-stretch flex">
      <button type="button" class={[text_link_class("action"), "h-full"]} phx-click="open" phx-target={@myself}>
        <.icon name="lucide-share-2" class="w-4 h-4" />
        {gettext("Share")}
      </button>

      <.dialog :if={@open} id={"#{@id}-dialog"} title={gettext("Share link")} on_close={JS.push("close", target: @myself)}>
        <:description>
          {gettext("Anyone with the link can read “%{title}” without an account until it expires.",
            title: @title
          )}
        </:description>

        <ul :if={@shares != []} class="space-y-4 mb-6">
          <li :for={share <- @shares} id={"#{@id}-share-#{share.id}"} class="space-y-1.5">
            <div class="flex items-center gap-2">
              <.text_input
                id={"#{@id}-url-#{share.id}"}
                name="share_url"
                value={link_url(@base_url, share)}
                readonly
                mono
                onfocus="this.select()"
                class="flex-1 min-w-0"
              />
              <.icon_button
                id={"#{@id}-copy-#{share.id}"}
                type="button"
                icon="lucide-copy"
                label={gettext("Copy")}
                phx-hook="CopyValue"
                data-target={"#{@id}-url-#{share.id}"}
                data-copied-label={gettext("Copied")}
              />
              <.icon_button
                type="button"
                icon="lucide-trash"
                label={gettext("Revoke")}
                phx-click="revoke"
                phx-value-id={share.id}
                phx-target={@myself}
              />
            </div>
            <div class="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
              <p class="text-xs text-muted">
                {gettext("Expires")}
                <.local_time id={"#{@id}-expires-#{share.id}"} value={share.expires_at} format="datetime" />
                <span :if={share.allow_download}>
                  · {ngettext("1 download", "%{count} downloads", share.download_count)}
                </span>
              </p>
              <.toggle
                id={"#{@id}-download-#{share.id}"}
                on={share.allow_download}
                disabled={!share.allow_download and !@can_download}
                title={
                  if !share.allow_download and !@can_download,
                    do: gettext("You can't download from this library.")
                }
                phx-click="set_download"
                phx-value-id={share.id}
                phx-value-allow={to_string(!share.allow_download)}
                phx-target={@myself}
              >
                {gettext("Allow downloads")}
              </.toggle>
            </div>
          </li>
        </ul>

        <form id={"#{@id}-form"} phx-submit="create" phx-target={@myself} class="space-y-4">
          <.field
            :let={f}
            label={gettext("Link expires")}
            hint={gettext("At most %{count} days from now.", count: Shares.max_days())}
            id={"#{@id}-expires-field"}
          >
            <.date_picker
              id={"#{@id}-expires"}
              name="expires_on"
              label={gettext("Link expires")}
              value={@default}
              min={@min}
              max={@max}
              {f}
            />
          </.field>
          <div>
            <.checkbox
              id={"#{@id}-allow-download"}
              name="allow_download"
              unchecked_value="false"
              checked={@can_download}
              disabled={!@can_download}
            >
              {gettext("Allow downloads")}
            </.checkbox>
            <p class="mt-1 text-xs text-muted">
              {if @can_download,
                do: gettext("Off: the link only opens the reader."),
                else: gettext("You can't download from this library, so the link only opens the reader.")}
            </p>
          </div>
          <.dialog_footer>
            <.ink_button type="button" variant="ghost" size="md" phx-click="close" phx-target={@myself}>
              {gettext("Close")}
            </.ink_button>
            <.ink_button type="submit" size="md">
              {if @shares == [], do: gettext("Create link"), else: gettext("Create another link")}
            </.ink_button>
          </.dialog_footer>
        </form>
      </.dialog>
    </div>
    """
  end
end
