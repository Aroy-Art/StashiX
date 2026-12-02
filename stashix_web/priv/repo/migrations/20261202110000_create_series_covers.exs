# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Repo.Migrations.CreateSeriesCovers do
  use Ecto.Migration

  # The cover images of a series folder (cover.*, folder.*, poster.* and their
  # numbered variants), like book_covers. See docs/sidecar-covers-plan.md.
  def change do
    create table(:series_covers, primary_key: false) do
      add :id, :uuid, primary_key: true, default: fragment("gen_random_uuid()")
      add :series_id, references(:series, type: :uuid, on_delete: :delete_all), null: false
      add :path, :text, null: false
      add :blurhash, :string
      add :source, :string, null: false, default: "folder"
      add :variant, :integer, null: false, default: 0
      add :mtime, :utc_datetime
      add :size, :bigint
      add :main, :boolean, null: false, default: false
      add :pinned, :boolean, null: false, default: false
      timestamps()
    end

    create unique_index(:series_covers, [:series_id, :path])
    create unique_index(:series_covers, [:series_id], where: "main", name: :series_covers_one_main_index)
    create unique_index(:series_covers, [:series_id], where: "pinned", name: :series_covers_one_pinned_index)
  end
end
