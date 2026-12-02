# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Repo.Migrations.BookCoverVariants do
  use Ecto.Migration

  # A book can have several covers: sidecar images next to the file (base and
  # numbered variants), Calibre's cover.jpg and the cover taken from the file
  # itself. One is main; an admin may pin another. See docs/sidecar-covers-plan.md.
  def up do
    alter table(:book_covers) do
      # Sidecar rows point into the library, where paths outgrow varchar(255).
      modify :path, :text, null: false, from: {:string, null: false}
      add :source, :string, null: false, default: "embedded"
      add :variant, :integer, null: false, default: 0
      add :mtime, :utc_datetime
      add :size, :bigint
      add :main, :boolean, null: false, default: false
      add :pinned, :boolean, null: false, default: false
    end

    # Existing rows are the one cover each book had. Their source is unknown
    # (sidecars were copied into the thumbnail dir); the next scan corrects it.
    execute "UPDATE book_covers SET main = true"

    drop unique_index(:book_covers, [:book_id])
    create unique_index(:book_covers, [:book_id, :path])
    create unique_index(:book_covers, [:book_id], where: "main", name: :book_covers_one_main_index)
    create unique_index(:book_covers, [:book_id], where: "pinned", name: :book_covers_one_pinned_index)
  end

  def down do
    execute "DELETE FROM book_covers WHERE NOT main"

    drop unique_index(:book_covers, [:book_id], name: :book_covers_one_pinned_index)
    drop unique_index(:book_covers, [:book_id], name: :book_covers_one_main_index)
    drop unique_index(:book_covers, [:book_id, :path])
    create unique_index(:book_covers, [:book_id])

    alter table(:book_covers) do
      remove :source
      remove :variant
      remove :mtime
      remove :size
      remove :main
      remove :pinned
      modify :path, :string, null: false, from: {:text, null: false}
    end
  end
end
