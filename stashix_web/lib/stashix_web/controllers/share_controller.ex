# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.ShareController do
  @moduledoc """
  The cover and files behind a share link (see `Stashix.Shares` and
  `StashixWeb.ShareLive`). No account needed: the token is the permission,
  checked again on every request.
  """
  use StashixWeb, :controller

  import StashixWeb.CoverHelper, only: [serve_cover: 3]

  alias Stashix.Shares
  alias StashixWeb.DownloadController

  def cover(conn, %{"token" => token} = params) do
    with {:ok, _share, %{cover_path: path}} when is_binary(path) <- Shares.fetch(token),
         true <- File.exists?(path) do
      conn
      # A revoked link should stop showing the cover too; no shared caches.
      |> register_before_send(&put_resp_header(&1, "cache-control", "private, max-age=600"))
      |> serve_cover(path, Map.take(params, ["s"]))
    else
      _ -> not_found(conn)
    end
  end

  @doc """
  Opens the reader on a shared book: notes the link in the session (so the
  book's pages and file load, see `StashixWeb.Plugs.MediaAuth`) and goes to
  the guest reader.
  """
  def open(conn, %{"token" => token, "book_id" => book_id}) do
    with {:ok, _share, content} <- Shares.fetch(token),
         # The id, or the slug the reader's URL carries.
         %{} = book <- Enum.find(content.books, &(book_id in [&1.id, Phoenix.Param.to_param(&1)])) do
      conn
      |> put_session("share_grants", Shares.grant(get_session(conn, "share_grants"), token))
      |> redirect(to: ~p"/share/#{token}/read/#{book}")
    else
      _ -> redirect(conn, to: ~p"/share/#{token}")
    end
  end

  @doc "One file of the shared book or series."
  def file(conn, %{"token" => token, "file_id" => file_id}) do
    with {:ok, share, %{downloadable: true} = content} <- Shares.fetch(token),
         %{} = file <- Enum.find(content.files, &(&1.id == file_id)) do
      Shares.record_download(share)
      DownloadController.send_files(conn, [file], "")
    else
      _ -> not_found(conn)
    end
  end

  @doc "Every file, as a ZIP (one file is sent as itself)."
  def download(conn, %{"token" => token}) do
    case Shares.fetch(token) do
      {:ok, share, %{downloadable: true, files: [_ | _] = files, title: title}} ->
        Shares.record_download(share)
        DownloadController.send_files(conn, files, title)

      _ ->
        not_found(conn)
    end
  end

  defp not_found(conn), do: conn |> put_resp_content_type("text/plain") |> send_resp(404, "Not found")
end
