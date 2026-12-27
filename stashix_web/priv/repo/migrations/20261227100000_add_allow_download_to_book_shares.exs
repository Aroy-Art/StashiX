# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Repo.Migrations.AddAllowDownloadToBookShares do
  use Ecto.Migration

  # A share link can be read-only: the reader, no download buttons.
  def change do
    alter table(:book_shares) do
      add :allow_download, :boolean, null: false, default: true
    end
  end
end
