# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Library.SeriesCover do
  @moduledoc """
  One cover image in a series folder: `cover.*`, `folder.*` or `poster.*`
  (`variant` 0) or a numbered variant of one. Exactly one is `main`;
  `pinned` marks an admin's choice of main. Unrated: only users who may see
  every book of the series get it (see `Stashix.Library.series_folder_cover/2`).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "series_covers" do
    field :path, :string
    field :blurhash, :string
    field :source, Ecto.Enum, values: [:folder], default: :folder
    field :variant, :integer, default: 0
    field :mtime, :utc_datetime
    field :size, :integer
    field :main, :boolean, default: false
    field :pinned, :boolean, default: false

    belongs_to :series, Stashix.Library.Series

    timestamps()
  end

  def changeset(cover, attrs) do
    cover
    |> cast(attrs, [:path, :blurhash, :series_id, :source, :variant, :mtime, :size, :main, :pinned])
    |> validate_required([:path, :series_id, :source])
    |> unique_constraint([:series_id, :path])
    |> unique_constraint(:series_id, name: :series_covers_one_main_index)
    |> unique_constraint(:series_id, name: :series_covers_one_pinned_index)
  end
end
