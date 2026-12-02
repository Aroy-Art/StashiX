# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Covers do
  @moduledoc """
  Finds and stores the cover images of books (and, later, series folders).

  A cover image is a *base* file named like what it covers (`Saga 001.jpg`
  next to `Saga 001.cbz`) or a numbered *variant* of it: the base stem, a
  separator and a number (`Saga 001-1.jpg`, `Saga 001_2.png`,
  `Saga 001 (3).webp`, `Saga 001.4.jpg`). Extensions are matched without
  regard to case. A plain space is not a separator: book names already end in
  numbers. When an image's stem is exactly another book's stem in the same
  folder, it belongs to that book. See `docs/sidecar-covers-plan.md` (S4).
  """

  alias Stashix.Media.Formats

  @image_exts ~w(.jpg .jpeg .png .webp .avif .gif)

  @typedoc "A cover image found on disk."
  @type found :: %{
          path: Path.t(),
          source: :sidecar | :calibre,
          variant: non_neg_integer(),
          mtime: DateTime.t(),
          size: non_neg_integer()
        }

  @doc "Image extensions read as covers (lower case)."
  def image_extensions, do: @image_exts

  @doc "Whether `path` is named like a cover image."
  def image?(path), do: String.downcase(Path.extname(path)) in @image_exts

  @doc """
  The cover images next to the book at `file_path`: its base sidecar and
  numbered variants, then Calibre's `cover.jpg` when the folder is a Calibre
  book folder. Sorted base first, then by variant number, ties by file name.
  One listing of the folder; files that vanish mid-way are skipped.
  """
  @spec find_book_sidecars(Path.t()) :: [found()]
  def find_book_sidecars(file_path) do
    dir = Path.dirname(file_path)
    stem = Formats.stem(file_path)

    case File.ls(dir) do
      {:ok, names} ->
        book_stems = for n <- names, Formats.supported?(n), into: MapSet.new(), do: Formats.stem(n)

        sidecars =
          for name <- names,
              image?(name),
              variant = variant_of(Path.rootname(name), stem, book_stems),
              found = stat(Path.join(dir, name), :sidecar, variant),
              do: found

        sidecars
        |> Enum.sort_by(&{&1.variant, Path.basename(&1.path)})
        |> Kernel.++(List.wrap(calibre_cover(dir, names)))

      {:error, _} ->
        []
    end
  end

  @doc """
  The variant number of an image whose stem is `image_stem` as a cover of
  `stem`: 0 for the base file, N for a numbered variant, nil when it is not
  one. `other_stems` are the stems of the books in the folder: an image named
  exactly like one of them is that book's, not a variant of `stem`.
  """
  @spec variant_of(String.t(), String.t(), MapSet.t() | [String.t()]) :: non_neg_integer() | nil
  def variant_of(image_stem, stem, other_stems \\ [])

  def variant_of(stem, stem, _other_stems), do: 0

  def variant_of(image_stem, stem, other_stems) do
    with true <- String.starts_with?(image_stem, stem),
         false <- image_stem in other_stems,
         rest = binary_part(image_stem, byte_size(stem), byte_size(image_stem) - byte_size(stem)),
         [_ | groups] <- Regex.run(~r/^(?:[-_.](\d+)| \((\d+)\))$/, rest) do
      groups |> Enum.find(&(&1 != "")) |> String.to_integer()
    else
      _ -> nil
    end
  end

  # A Calibre book folder (it has a metadata.opf) keeps its cover as cover.jpg.
  defp calibre_cover(dir, names) do
    if "metadata.opf" in names and "cover.jpg" in names,
      do: stat(Path.join(dir, "cover.jpg"), :calibre, 0)
  end

  @doc "A found-cover map for the image at `path`, or nil when it is not a regular file."
  @spec stat(Path.t(), :sidecar | :calibre, non_neg_integer()) :: found() | nil
  def stat(path, source, variant) do
    case File.stat(path, time: :posix) do
      {:ok, %File.Stat{type: :regular, mtime: mtime, size: size}} ->
        %{path: path, source: source, variant: variant, mtime: DateTime.from_unix!(mtime), size: size}

      _ ->
        nil
    end
  end
end
