# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Library.BookCover do
  @moduledoc """
  One cover image of a book. A book can have several: sidecar images next to
  its file (`source: :sidecar`, `variant` 0 for the base file, N for `-N`),
  Calibre's `cover.jpg` (`:calibre`) and the cover taken from the file itself
  (`:embedded`, stored in `:thumbnail_dir`). Exactly one is `main`; `pinned`
  marks an admin's choice of main.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @sources [:embedded, :sidecar, :calibre]

  schema "book_covers" do
    field :path, :string
    field :blurhash, :string
    field :source, Ecto.Enum, values: @sources, default: :embedded
    field :variant, :integer, default: 0
    # Stamp of the file at `path`, to spot a replaced image; nil for embedded.
    field :mtime, :utc_datetime
    field :size, :integer
    field :main, :boolean, default: false
    field :pinned, :boolean, default: false

    belongs_to :book, Stashix.Library.Book

    timestamps()
  end

  def sources, do: @sources

  def changeset(cover, attrs) do
    cover
    |> cast(attrs, [:path, :blurhash, :book_id, :source, :variant, :mtime, :size, :main, :pinned])
    |> validate_required([:path, :book_id, :source])
    |> unique_constraint([:book_id, :path])
    |> unique_constraint(:book_id, name: :book_covers_one_main_index)
    |> unique_constraint(:book_id, name: :book_covers_one_pinned_index)
  end
end
