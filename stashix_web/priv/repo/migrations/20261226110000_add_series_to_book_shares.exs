# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Repo.Migrations.AddSeriesToBookShares do
  use Ecto.Migration

  # A share link is to one book or to a whole series, never both.
  def change do
    alter table(:book_shares) do
      add :series_id, references(:series, type: :uuid, on_delete: :delete_all)
      modify :book_id, :uuid, null: true, from: {:uuid, null: false}
    end

    create index(:book_shares, [:series_id])

    create constraint(:book_shares, :book_shares_one_item, check: "num_nonnulls(book_id, series_id) = 1")
  end
end
