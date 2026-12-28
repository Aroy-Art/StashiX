# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix do
  @moduledoc """
  Stashix keeps the contexts that define your domain
  and business logic.

  Contexts are also responsible for managing your data, regardless
  if it comes from the database, an external API or others.
  """

  @version Mix.Project.config()[:version]

  @doc """
  Where this instance's source code lives, shown on Settings → About and sent
  in the User-Agent. Set with `STASHIX_SOURCE_URL`.
  """
  def source_url, do: Application.fetch_env!(:stashix, :source_url)

  @doc """
  User-Agent sent to metadata sources and image hosts. Set with
  `STASHIX_USER_AGENT`; defaults to `Stashix/<version> (+<source_url>)`.
  """
  def user_agent do
    Application.get_env(:stashix, :user_agent) || "Stashix/#{@version} (+#{source_url()})"
  end
end
