# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.CoverHelper do
  import Plug.Conn

  alias Stashix.Media.ImageResizer

  # Spelled out as atoms so they exist as soon as this module is loaded.
  # String.to_existing_atom/1 relied on ImageResizer having been loaded first,
  # which in dev (lazy module loading) made the first sized request a 500.
  @sizes %{"sx" => :sx, "s" => :s, "m" => :m, "l" => :l, "lg" => :lg, "xl" => :xl}
  @valid_sizes Map.keys(@sizes)

  # s= predefined size → resize and cache to disk
  def serve_cover(conn, path, %{"s" => s} = params) when s in @valid_sizes do
    size = Map.fetch!(@sizes, s)
    format = if webp_supported?(conn), do: :webp, else: :jpeg
    content_type = if format == :webp, do: "image/webp", else: "image/jpeg"

    case ImageResizer.resize(path, size, format) do
      {:ok, resized_path} ->
        conn
        |> put_resp_content_type(content_type)
        |> put_resp_header("cache-control", cache_control(params))
        |> put_resp_header("vary", "Accept")
        |> send_file(200, resized_path)

      {:error, _} ->
        serve_cover(conn, path, Map.delete(params, "s"))
    end
  end

  # w= arbitrary width → resize on the fly, no disk write
  def serve_cover(conn, path, %{"w" => w} = _params) do
    case Integer.parse(w) do
      {width, _} when width > 0 ->
        format = if webp_supported?(conn), do: :webp, else: :jpeg
        content_type = if format == :webp, do: "image/webp", else: "image/jpeg"

        case ImageResizer.resize_transient(path, width, format) do
          {:ok, binary} ->
            conn
            |> put_resp_content_type(content_type)
            |> put_resp_header("vary", "Accept")
            |> send_resp(200, binary)

          {:error, _} ->
            serve_cover(conn, path, %{})
        end

      _ ->
        serve_cover(conn, path, %{})
    end
  end

  # No resize param → serve original file
  def serve_cover(conn, path, params) do
    conn
    |> put_resp_content_type(MIME.from_path(path))
    |> put_resp_header("cache-control", cache_control(params))
    |> send_file(200, path)
  end

  # A URL with v= names one version of the image (a new image gets a new
  # tag, see Stashix.Covers.version/1), so it can be kept for good; without,
  # a day.
  defp cache_control(%{"v" => v}) when v != "", do: "public, max-age=31536000, immutable"
  defp cache_control(_params), do: "public, max-age=86400"

  defp webp_supported?(conn) do
    conn
    |> get_req_header("accept")
    |> Enum.any?(&String.contains?(&1, "image/webp"))
  end
end
