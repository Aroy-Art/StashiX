# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Shares.Share do
  @moduledoc """
  A link that lets anyone download one book's files, or a whole series',
  until `expires_at`.
  Nothing secret is stored: the link's token is derived from the id (see
  `Stashix.Shares.token/1`), so it can be shown again, and deleting the row
  revokes it.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "book_shares" do
    field :expires_at, :utc_datetime
    field :download_count, :integer, default: 0
    field :last_used_at, :utc_datetime
    # Off: the link only opens the reader (see Stashix.Shares).
    field :allow_download, :boolean, default: true

    # One of the two is set.
    belongs_to :book, Stashix.Library.Book
    belongs_to :series, Stashix.Library.Series
    belongs_to :user, Stashix.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
