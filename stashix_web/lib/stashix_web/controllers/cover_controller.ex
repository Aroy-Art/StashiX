# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.CoverController do
  @moduledoc """
  Every cover of a book or series: the list, and each image on its own. The
  `…/cover` routes of `BookController` and `SeriesController` keep serving
  the main one.
  """
  use StashixWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Stashix.{Covers, Library}
  alias StashixWeb.Schemas

  import StashixWeb.CoverHelper, only: [serve_cover: 3]

  @uuid %OpenApiSpex.Schema{type: :string, format: :uuid}

  @image_params [
    s: [
      in: :query,
      schema: %OpenApiSpex.Schema{type: :string, enum: ~w(sx s m l lg xl)},
      description: "Predefined size, cached"
    ],
    w: [in: :query, type: :integer, description: "Resize to width in px"],
    v: [
      in: :query,
      type: :string,
      description: "Version tag from the covers list; the image is cached for good with it"
    ]
  ]

  operation :book_covers,
    summary: "List a book's covers",
    description: "Sidecar images, Calibre's cover and the one taken from the file, main first.",
    tags: ["Books"],
    security: [%{"Bearer" => []}],
    parameters: [id: [in: :path, schema: @uuid, required: true]],
    responses: [
      ok: {"Covers", "application/json", Schemas.CoverList},
      unauthorized: {"Unauthorized", "application/json", Schemas.Error}
    ]

  def book_covers(conn, %{"id" => id}) do
    covers = Library.list_book_covers(conn.assigns.access, id)
    json(conn, %{covers: Enum.map(covers, &cover_json(&1, ~p"/api/books/#{id}/covers/#{&1.id}"))})
  end

  operation :series_covers,
    summary: "List a series' folder covers",
    description:
      "cover.*, folder.* and poster.* images in the series folder, main first. " <>
        "Empty when the caller may not see every book in the series.",
    tags: ["Series"],
    security: [%{"Bearer" => []}],
    parameters: [id: [in: :path, schema: @uuid, required: true]],
    responses: [
      ok: {"Covers", "application/json", Schemas.CoverList},
      unauthorized: {"Unauthorized", "application/json", Schemas.Error}
    ]

  def series_covers(conn, %{"id" => id}) do
    covers = Library.list_series_covers(conn.assigns.access, id)
    json(conn, %{covers: Enum.map(covers, &cover_json(&1, ~p"/api/series/#{id}/covers/#{&1.id}"))})
  end

  operation :book_cover,
    summary: "Get one of a book's covers",
    tags: ["Books", "Media"],
    parameters:
      [
        id: [in: :path, schema: @uuid, required: true],
        cover_id: [in: :path, schema: @uuid, required: true]
      ] ++ @image_params,
    responses: [
      ok: {"Cover image", "image/jpeg", %OpenApiSpex.Schema{type: :string, format: :binary}},
      not_found: {"No such cover", "application/json", Schemas.Error}
    ]

  def book_cover(conn, %{"id" => id, "cover_id" => cover_id} = params) do
    serve(conn, Library.get_book_cover!(conn.assigns.access, id, cover_id), params)
  end

  operation :series_cover,
    summary: "Get one of a series' folder covers",
    tags: ["Series", "Media"],
    parameters:
      [
        id: [in: :path, schema: @uuid, required: true],
        cover_id: [in: :path, schema: @uuid, required: true]
      ] ++ @image_params,
    responses: [
      ok: {"Cover image", "image/jpeg", %OpenApiSpex.Schema{type: :string, format: :binary}},
      not_found: {"No such cover", "application/json", Schemas.Error}
    ]

  def series_cover(conn, %{"id" => id, "cover_id" => cover_id} = params) do
    serve(conn, Library.get_series_folder_cover!(conn.assigns.access, id, cover_id), params)
  end

  @pin_params [
    id: [in: :path, schema: @uuid, required: true],
    cover_id: [in: :path, schema: @uuid, required: true]
  ]

  operation :pin_book_cover,
    summary: "Make one of a book's covers its main cover (admin)",
    description: "Stays main through rescans while its file is there. Returns the book's covers.",
    tags: ["Books"],
    security: [%{"Bearer" => []}],
    parameters: @pin_params,
    responses: [
      ok: {"Covers", "application/json", Schemas.CoverList},
      forbidden: {"Not an admin", "application/json", Schemas.Error}
    ]

  def pin_book_cover(conn, %{"id" => id, "cover_id" => cover_id}) do
    conn.assigns.access |> Library.get_book_cover!(id, cover_id) |> Covers.pin()
    book_covers(conn, %{"id" => id})
  end

  operation :unpin_book_cover,
    summary: "Reset a book's main cover to the naming rule (admin)",
    tags: ["Books"],
    security: [%{"Bearer" => []}],
    parameters: @pin_params,
    responses: [
      ok: {"Covers", "application/json", Schemas.CoverList},
      forbidden: {"Not an admin", "application/json", Schemas.Error}
    ]

  def unpin_book_cover(conn, %{"id" => id, "cover_id" => cover_id}) do
    conn.assigns.access |> Library.get_book_cover!(id, cover_id) |> Covers.unpin()
    book_covers(conn, %{"id" => id})
  end

  operation :pin_series_cover,
    summary: "Make one of a series' folder covers its main cover (admin)",
    description: "Stays main through rescans while its file is there. Returns the series' covers.",
    tags: ["Series"],
    security: [%{"Bearer" => []}],
    parameters: @pin_params,
    responses: [
      ok: {"Covers", "application/json", Schemas.CoverList},
      forbidden: {"Not an admin", "application/json", Schemas.Error}
    ]

  def pin_series_cover(conn, %{"id" => id, "cover_id" => cover_id}) do
    conn.assigns.access |> Library.get_series_folder_cover!(id, cover_id) |> Covers.pin()
    series_covers(conn, %{"id" => id})
  end

  operation :unpin_series_cover,
    summary: "Reset a series' main folder cover to the naming rule (admin)",
    tags: ["Series"],
    security: [%{"Bearer" => []}],
    parameters: @pin_params,
    responses: [
      ok: {"Covers", "application/json", Schemas.CoverList},
      forbidden: {"Not an admin", "application/json", Schemas.Error}
    ]

  def unpin_series_cover(conn, %{"id" => id, "cover_id" => cover_id}) do
    conn.assigns.access |> Library.get_series_folder_cover!(id, cover_id) |> Covers.unpin()
    series_covers(conn, %{"id" => id})
  end

  defp serve(conn, cover, params) do
    if File.regular?(cover.path) do
      serve_cover(conn, cover.path, Map.take(params, ["s", "w", "v"]))
    else
      conn |> put_status(:not_found) |> json(%{error: "cover file missing"})
    end
  end

  defp cover_json(cover, path) do
    %{
      id: cover.id,
      source: cover.source,
      variant: cover.variant,
      main: cover.main,
      pinned: cover.pinned,
      blurhash: cover.blurhash,
      url: StashixWeb.CoverUrl.put_query(path, v: Covers.version(cover))
    }
  end
end
