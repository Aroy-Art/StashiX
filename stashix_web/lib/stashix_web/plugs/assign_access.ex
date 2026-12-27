# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.Plugs.AssignAccess do
  @moduledoc """
  Assigns `:access` (a `Stashix.Library.Access`) for the authenticated user,
  unless an earlier plug set it (a share link's guest, see
  `StashixWeb.Plugs.MediaAuth`).
  """
  import Plug.Conn

  alias Stashix.Library.Access

  def init(opts), do: opts

  def call(%{assigns: %{access: %Access{}}} = conn, _opts), do: conn

  def call(conn, _opts) do
    user = conn.assigns[:current_user] || Guardian.Plug.current_resource(conn)
    assign(conn, :access, Access.for_user(user))
  end
end
