# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.Plugs.MediaAuth do
  import Plug.Conn

  alias Stashix.Auth.TokenHelper

  def init(opts), do: opts

  def call(conn, _opts) do
    session = get_session(conn)

    case guest_access(conn, session) do
      nil -> authenticate_user(conn, session)
      access -> assign(conn, :access, access)
    end
  end

  # A share link's reader (see Stashix.Shares): the session holds the tokens
  # of links whose reader was opened here; they open the shared books' cover,
  # pages and file, nothing else. Checked before the account so a signed-in
  # user reading someone else's link sees the shared book too.
  defp guest_access(%{path_info: ["api", "books", book_id, part | _]}, %{"share_grants" => [_ | _] = grants})
       when part in ~w(cover page file epub) do
    case Ecto.UUID.cast(book_id) do
      {:ok, id} -> Stashix.Shares.granted_access(grants, id)
      :error -> nil
    end
  end

  defp guest_access(_conn, _session), do: nil

  defp authenticate_user(conn, session) do
    case authenticate(session) do
      {:ok, user} ->
        assign(conn, :current_user, user)

      :error ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(401, Jason.encode!(%{error: "unauthorized"}))
        |> halt()
    end
  end

  defp authenticate(session) do
    access_token = session["guardian_default_token"]

    case access_token && TokenHelper.resource_from_token(access_token) do
      {:ok, user} ->
        {:ok, user}

      _ ->
        refresh_token = session["guardian_refresh_token"]

        case refresh_token && TokenHelper.refresh_tokens(refresh_token) do
          {:ok, user, _access, _refresh} -> {:ok, user}
          _ -> :error
        end
    end
  end
end
