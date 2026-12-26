# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Repo.Migrations.CreateBookShares do
  use Ecto.Migration

  # Links that let anyone download one book until they expire. See
  # Stashix.Shares. Making them is off for every user until an admin allows it.
  def change do
    alter table(:users) do
      add :can_share, :boolean, null: false, default: false
    end

    create table(:book_shares, primary_key: false) do
      add :id, :uuid, primary_key: true, default: fragment("gen_random_uuid()")
      add :book_id, references(:books, type: :uuid, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :expires_at, :utc_datetime, null: false
      add :download_count, :integer, null: false, default: 0
      add :last_used_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:book_shares, [:book_id])
    create index(:book_shares, [:user_id])
    create index(:book_shares, [:expires_at])
  end
end
