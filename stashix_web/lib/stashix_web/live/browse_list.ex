# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.Live.BrowseList do
  @moduledoc """
  Paging, sorting and the library filter shared by the All Books, All Series
  and All Issues pages. Each page passes its own path, e.g. `~p"/books"`.
  """

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [push_patch: 2]

  @doc "Assigns `page`, `sort` and `library_id` from the URL params."
  def assign_params(socket, params) do
    assign(socket,
      page: max(1, String.to_integer(params["page"] || "1")),
      sort: params["sort"] || socket.assigns.sort,
      library_id: params["library"] || nil
    )
  end

  @doc "The `filter_library`, `sort` and `goto_page` events, patched to `base_path`."
  def handle_event("filter_library", %{"id" => id}, socket, base_path) do
    library_id = if id == "", do: nil, else: id
    {:noreply, push_patch(socket, to: path(base_path, 1, socket.assigns.sort, library_id))}
  end

  def handle_event("sort", %{"value" => sort}, socket, base_path) do
    {:noreply, push_patch(socket, to: path(base_path, 1, sort, socket.assigns.library_id))}
  end

  def handle_event("goto_page", %{"page" => p}, socket, base_path) do
    page = String.to_integer(p) |> max(1) |> min(socket.assigns.total_pages)
    {:noreply, push_patch(socket, to: path(base_path, page, socket.assigns.sort, socket.assigns.library_id))}
  end

  defp path(base_path, page, sort, library_id) do
    params = %{page: page, sort: sort}
    params = if library_id, do: Map.put(params, :library, library_id), else: params
    base_path <> "?" <> Plug.Conn.Query.encode(params)
  end
end
