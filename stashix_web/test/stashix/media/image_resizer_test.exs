# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Media.ImageResizerTest do
  use ExUnit.Case, async: true

  alias Stashix.Media.ImageResizer

  setup do
    dir = Path.join(System.tmp_dir!(), "resizer-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{path: Path.join(dir, "cover.jpg")}
  end

  defp write(path, color, mtime) do
    File.write!(path, Image.new!(40, 60, color: color) |> Image.write!(:memory, suffix: ".jpg"))
    File.touch!(path, mtime)
  end

  defp pixel(path), do: path |> File.read!() |> Image.from_binary!() |> Image.get_pixel!(2, 2)

  test "a replaced image is resized again, not served from the cache", %{path: path} do
    write(path, :red, 1_700_000_000)
    {:ok, red} = ImageResizer.resize(path, :sx)
    [r, _, _] = pixel(red)
    assert r > 200

    old_stamp = ImageResizer.stamp(path)
    write(path, :blue, 1_700_000_100)
    {:ok, blue} = ImageResizer.resize(path, :sx)
    assert blue != red
    [_, _, b] = pixel(blue)
    assert b > 200

    assert :ok = ImageResizer.bust_cache(path, old_stamp)
    refute File.exists?(red)
    assert File.exists?(blue)
  end

  test "the key takes a DateTime mtime like the DB stores it", %{path: path} do
    write(path, :red, 1_700_000_000)
    {mtime, size} = ImageResizer.stamp(path)

    assert ImageResizer.cache_key(path, {DateTime.from_unix!(mtime), size}) ==
             ImageResizer.cache_key(path, {mtime, size})
  end
end
