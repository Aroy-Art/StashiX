# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Shares.PruneWorker do
  @moduledoc "Deletes expired share links once a day (see `Stashix.Shares`)."
  use Oban.Worker, queue: :health, max_attempts: 1

  @impl Oban.Worker
  def perform(_job) do
    Stashix.Shares.prune_expired()
    :ok
  end
end
