# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.CoverUrl do
  @moduledoc """
  URLs of main cover images, tagged with `v=` (`Stashix.Covers.version/1`)
  so a browser asks again once the image is replaced (S7). The tag is only
  there when the cover is at hand: a book whose `:cover` is not loaded gets
  the bare URL.
  """

  alias Stashix.Covers

  @doc "The main cover of `book` (anything with an `:id`, and its `:cover` when loaded)."
  def book(book, query \\ []), do: put_query("/api/books/#{book.id}/cover", [{:v, book_version(book)} | query])

  @doc "The `v=` tag of a book's main cover, when its `:cover` is loaded."
  def book_version(book), do: Covers.version(loaded_cover(book))

  @doc """
  The cover of `series` as the user sees it (folder cover or first issue's).
  Tagged by the blurhash of that image, as `Stashix.Library` attaches it to
  series in lists (`:cover_blurhash`).
  """
  def series(series, query \\ []) do
    v = Covers.version(%{blurhash: Map.get(series, :cover_blurhash)})
    put_query("/api/series/#{series.id}/cover", [{:v, v} | query])
  end

  @doc "Adds `query` (nil values skipped) to `url`, which may have a query already."
  def put_query(url, query) do
    case for({k, v} <- query, v != nil, do: {k, v}) do
      [] -> url
      query -> url <> if(String.contains?(url, "?"), do: "&", else: "?") <> URI.encode_query(query)
    end
  end

  defp loaded_cover(%{cover: %{} = cover}), do: if(Ecto.assoc_loaded?(cover), do: cover)
  defp loaded_cover(_), do: nil
end
