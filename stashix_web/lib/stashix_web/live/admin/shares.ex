# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.AdminLive.Shares do
  @moduledoc """
  Shares tab: every share link still good (see `Stashix.Shares`), who made
  it and when it ends, with a switch for downloads and buttons to copy or open
  the link and to revoke it.

  Markup only: `StashixWeb.AdminLive` owns the state and handles every event.
  """
  use StashixWeb, :html

  attr(:shares, :list, required: true)
  attr(:base_url, :string, required: true)

  def tab(assigns) do
    ~H"""
    <div class="space-y-4">
      <div>
        <.display_heading level={1} class="text-4xl!">{gettext("Shares")}</.display_heading>
        <p class="mt-1 text-sm text-muted">
          {gettext("Active share links. Who may make them is set per user under Users → Permissions.")}
        </p>
      </div>

      <.data_table id="shares" rows={@shares} row_id={&"share-#{&1.id}"}>
        <:col :let={share} label={gettext("Book or series")}>
          <%= if share.book do %>
            <.link navigate={~p"/book/#{share.book}"} class="text-fg hover:text-accent transition-colors">
              {share.book.title}
            </.link>
            <p :if={share.book.series} class="text-xs text-muted">{share.book.series.name}</p>
          <% else %>
            <.link navigate={~p"/series/#{share.series}"} class="text-fg hover:text-accent transition-colors">
              {share.series.name}
            </.link>
            <p class="text-xs text-muted">{gettext("Whole series")}</p>
          <% end %>
        </:col>
        <:col :let={share} label={gettext("Created by")}>{share.user.display_name || share.user.username}</:col>
        <:col :let={share} label={gettext("Created")} class="whitespace-nowrap">
          <.local_time id={"share-created-#{share.id}"} value={share.inserted_at} format="datetime" />
        </:col>
        <:col :let={share} label={gettext("Expires")} class="whitespace-nowrap">
          <.local_time id={"share-expires-#{share.id}"} value={share.expires_at} format="datetime" />
        </:col>
        <:col :let={share} label={gettext("Downloads")} align="right">
          <div class="flex items-center justify-end gap-3">
            <span :if={share.allow_download}>{share.download_count}</span>
            <span :if={!share.allow_download} class="text-xs text-muted">{gettext("Read only")}</span>
            <.toggle
              id={"share-download-#{share.id}"}
              on={share.allow_download}
              aria-label={gettext("Allow downloads")}
              title={gettext("Allow downloads")}
              phx-click="set_share_download"
              phx-value-id={share.id}
              phx-value-allow={to_string(!share.allow_download)}
            />
          </div>
        </:col>
        <:action :let={share}>
          <% url = @base_url <> ~p"/share/#{Stashix.Shares.token(share)}" %>
          <input type="hidden" id={"share-url-#{share.id}"} value={url} />
          <.icon_button
            id={"share-copy-#{share.id}"}
            type="button"
            icon="lucide-copy"
            label={gettext("Copy link")}
            title={gettext("Copy link")}
            phx-hook="CopyValue"
            data-target={"share-url-#{share.id}"}
            data-copied-label={gettext("Copied")}
          />
          <.icon_button
            icon="lucide-external-link"
            label={gettext("Open link")}
            title={gettext("Open link")}
            href={url}
            target="_blank"
            rel="noopener"
          />
          <.ink_button
            variant="danger"
            size="md"
            phx-click="show_confirm"
            phx-value-event="revoke_share"
            phx-value-id={share.id}
            phx-value-title={gettext("Revoke link")}
            phx-value-message={
              gettext("Revoke the link to \"%{title}\"? Anyone holding it loses access.", title: item_title(share))
            }
            phx-value-label={gettext("Revoke")}
          >
            {gettext("Revoke")}
          </.ink_button>
        </:action>
        <:empty>{gettext("No active share links.")}</:empty>
      </.data_table>
    </div>
    """
  end

  defp item_title(%{book: %{title: title}}), do: title
  defp item_title(%{series: %{name: name}}), do: name
end
