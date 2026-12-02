# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Scanner.FileWatcherTest do
  use ExUnit.Case, async: true

  alias Stashix.Scanner.FileWatcher

  setup do
    dir = Path.join(System.tmp_dir!(), "watcher-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  defp touch(dir, names), do: Enum.each(names, &File.write!(Path.join(dir, &1), "x"))

  defp book_for(dir, name) do
    case FileWatcher.book_for_file(Path.join(dir, name)) do
      nil -> nil
      path -> Path.basename(path)
    end
  end

  describe "book_for_file/1" do
    test "a book is itself", %{dir: dir} do
      assert book_for(dir, "Batman 001.cbz") == "Batman 001.cbz"
    end

    test "a base cover and its variants go to their book", %{dir: dir} do
      touch(dir, ["Batman 001.cbz", "Batman 002.cbz"])

      for image <- ["Batman 001.jpg", "Batman 001-2.jpg", "Batman 001_3.PNG", "Batman 001 (4).avif", "Batman 001.5.gif"],
          do: assert(book_for(dir, image) == "Batman 001.cbz", image)
    end

    test "a deleted variant still finds its book", %{dir: dir} do
      # The image itself is gone by the time the event arrives.
      touch(dir, ["Batman 001.cbz"])
      assert book_for(dir, "Batman 001-2.jpg") == "Batman 001.cbz"
    end

    test "an image named exactly like another book goes to that book", %{dir: dir} do
      touch(dir, ["Batman 001.cbz", "Batman 001-1.cbz"])
      assert book_for(dir, "Batman 001-1.jpg") == "Batman 001-1.cbz"
    end

    test "images matching no book are ignored", %{dir: dir} do
      touch(dir, ["Batman 001.cbz"])
      assert book_for(dir, "Batman 001 2.jpg") == nil
      assert book_for(dir, "cover.jpg") == nil
      assert book_for(dir, "notes.txt") == nil
    end

    test "Calibre's cover.jpg goes to the folder's book", %{dir: dir} do
      touch(dir, ["Dune - Frank Herbert.epub", "metadata.opf"])
      assert book_for(dir, "cover.jpg") == "Dune - Frank Herbert.epub"
    end

    test "metadata sidecars keep working", %{dir: dir} do
      touch(dir, ["Batman 001.cbz"])
      assert book_for(dir, "Batman 001.xml") == "Batman 001.cbz"
    end
  end

  describe "interesting_event?/2" do
    test "deleting a cover image counts, deleting other files doesn't" do
      assert FileWatcher.interesting_event?("/x/Batman 001-2.jpg", [:deleted])
      assert FileWatcher.interesting_event?("/x/Batman 001.jpg", [:moved_from])
      refute FileWatcher.interesting_event?("/x/Batman 001.cbz", [:deleted])
      refute FileWatcher.interesting_event?("/x/Batman 001.xml", [:deleted])
      assert FileWatcher.interesting_event?("/x/Batman 001.cbz", [:modified])
      refute FileWatcher.interesting_event?("/x/Batman 001.jpg", [:attribute])
    end
  end
end
