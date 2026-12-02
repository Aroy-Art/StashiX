# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Media.ImageResizer do
  @quality 75
  @max_width 2000

  @sizes %{sx: 80, s: 150, m: 300, l: 450, lg: 600, xl: 900}

  def sizes, do: @sizes

  def size_width(size) when is_atom(size), do: Map.get(@sizes, size)

  # Resize to a predefined named size and cache the result to disk.
  def resize(source_path, size, format \\ :jpeg) when is_atom(size) do
    case Map.get(@sizes, size) do
      nil -> {:error, :invalid_size}
      width -> do_resize_cached(source_path, width, size, format)
    end
  end

  # Resize to an arbitrary pixel width without saving to disk. Returns binary.
  def resize_transient(source_path, width, format \\ :jpeg)
      when is_integer(width) and width > 0 do
    width = min(width, @max_width)
    vips_suffix = if format == :webp, do: ".webp[Q=#{@quality}]", else: ".jpg[Q=#{@quality}]"

    with {:ok, image} <- Image.thumbnail(source_path, "#{width}x9999"),
         {:ok, binary} <- Vix.Vips.Image.write_to_buffer(image, vips_suffix) do
      {:ok, binary}
    end
  end

  defp do_resize_cached(source_path, width, size, format) do
    cache_dir = resized_cache_dir()
    File.mkdir_p!(cache_dir)

    ext = if format == :webp, do: "webp", else: "jpg"
    cached_path = Path.join(cache_dir, "#{cache_key(source_path, stamp(source_path))}-#{size}.#{ext}")

    if File.exists?(cached_path) do
      {:ok, cached_path}
    else
      with {:ok, image} <- Image.thumbnail(source_path, "#{width}x9999"),
           {:ok, _} <- Image.write(image, cached_path, quality: @quality) do
        {:ok, cached_path}
      end
    end
  end

  @doc """
  Blurhash of an image, worked out from its cached `:sx` thumbnail so only
  the first call pays for decoding the full image. Nil when it can't be read.
  """
  def blurhash(source_path) do
    with {:ok, thumb} <- resize(source_path, :sx),
         {:ok, img} <- Image.open(thumb),
         {:ok, flat} <- Image.flatten(img),
         {:ok, hash} <- Image.Blurhash.encode(flat, x_components: 4, y_components: 3) do
      hash
    else
      _ -> nil
    end
  end

  @doc """
  The file's stamp, `{mtime, size}` (mtime in Unix seconds, or a
  `DateTime`), which keys the resize cache so a replaced image is never
  served from it. Nil when the file can't be read.
  """
  def stamp(path) do
    case File.stat(path, time: :posix) do
      {:ok, %{mtime: mtime, size: size}} -> {mtime, size}
      _ -> nil
    end
  end

  @doc "Resize-cache key of `path` as it was at `stamp`."
  def cache_key(path, {nil, _size}), do: cache_key(path, nil)
  def cache_key(path, {%DateTime{} = mtime, size}), do: cache_key(path, {DateTime.to_unix(mtime), size})
  def cache_key(path, {mtime, size}), do: md5("#{path}\0#{mtime}\0#{size}")
  def cache_key(path, nil), do: md5(path)

  defp md5(data), do: :crypto.hash(:md5, data) |> Base.encode16(case: :lower)

  @doc """
  Removes the resized copies of `source_path` made while it had `stamp`
  (default: its stamp now, so call it before replacing the file).
  """
  def bust_cache(source_path, stamp \\ :current) do
    stamp = if stamp == :current, do: stamp(source_path), else: stamp
    cache_dir = resized_cache_dir()
    key = cache_key(source_path, stamp)

    for ext <- ~w(jpg webp), size <- Map.keys(@sizes) do
      File.rm(Path.join(cache_dir, "#{key}-#{size}.#{ext}"))
    end

    :ok
  end

  defp resized_cache_dir do
    Application.get_env(:stashix, :image_cache_dir, "/tmp/stashix/cache/images/resized")
  end
end
