# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.AdminLive.Users do
  @moduledoc """
  Users tab: accounts, roles and per-library permissions.

  Markup only: `StashixWeb.AdminLive` owns the state and handles every event.
  """
  use StashixWeb, :html

  alias Stashix.Formatters

  attr(:current_user, :any, required: true)
  attr(:libraries, :any, required: true)
  attr(:saved_permissions, :any, required: true)
  attr(:selected_perm_user_id, :any, required: true)
  attr(:show_user_form, :any, required: true)
  attr(:user_permissions, :any, required: true)
  attr(:users, :any, required: true)

  @age_ratings [:unknown, :everyone, :teen, :teen_plus, :mature, :adult, :explicit]

  def tab(assigns) do
    ~H"""
    <div class="space-y-4">
      <div class="flex items-center justify-between">
        <.display_heading level={1} class="text-4xl!">{gettext("Users")}</.display_heading>
        <.ink_button size="md" phx-click="toggle_user_form">
          {gettext("Add User")}
        </.ink_button>
      </div>

      <%= if @show_user_form do %>
        <div class="bg-surface border border-edge rounded-lg p-6">
          <h3 class="font-display font-black uppercase text-2xl leading-none text-fg mb-4">{gettext("Create User")}</h3>
          <form phx-submit="create_user" class="grid grid-cols-1 sm:grid-cols-2 gap-4">
            <.field label={gettext("Email")}>
              <.text_input type="email" name="email" required />
            </.field>
            <.field label={gettext("Username")}>
              <.text_input name="username" required />
            </.field>
            <.field label={gettext("Password")}>
              <.text_input type="password" name="password" required minlength="8" />
            </.field>
            <.field label={gettext("Role")}>
              <.ink_select
                id="new-user-role"
                name="role"
                label={gettext("Role")}
                variant="field"
                value="user"
                options={[{gettext("User"), "user"}, {gettext("Admin"), "admin"}]}
              />
            </.field>
            <div class="col-span-full flex gap-2 justify-end">
              <.ink_button variant="ghost" size="md" type="button" phx-click="toggle_user_form">{gettext("Cancel")}</.ink_button>
              <.ink_button size="md" type="submit">{gettext("Create")}</.ink_button>
            </div>
          </form>
        </div>
      <% end %>

      <%!-- Mobile card list — hidden on sm+ --%>
      <div class="sm:hidden bg-surface rounded-lg ring-1 ring-edge divide-y divide-fg/10 overflow-hidden">
        <%= for user <- @users do %>
          <% perm_open = @selected_perm_user_id == user.id %>
          <div class="px-4 py-3">
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <p class="text-fg font-medium truncate">{user.username}</p>
                <p class="text-xs text-muted truncate">{user.email}</p>
                <p class="text-xs text-faint mt-0.5">
                  <.local_time
                    :if={user.last_seen_at}
                    id={"user-seen-mobile-#{user.id}"}
                    value={user.last_seen_at}
                    format="datetime"
                  />
                  <span :if={!user.last_seen_at}>{gettext("Never seen")}</span>
                </p>
              </div>
              <div class="flex items-center gap-2 shrink-0">
                <span class={[
                  "px-2 py-0.5 rounded text-xs font-medium",
                  if(user.role == :admin,
                    do: "bg-accent/15 text-accent",
                    else: "bg-raised text-muted"
                  )
                ]}>
                  {role_label(user.role)}
                </span>
                <%= if user.role != :admin do %>
                  <button
                    phx-click="show_user_permissions"
                    phx-value-id={user.id}
                    class={[
                      "text-xs transition-colors",
                      if(perm_open,
                        do: "text-accent hover:text-accent",
                        else: "text-muted hover:text-fg"
                      )
                    ]}
                  >
                    {gettext("Perms")}
                  </button>
                <% end %>
                <%= if user.id != @current_user.id do %>
                  <.ink_button
                    variant="danger"
                    size="md"
                    phx-click="show_confirm"
                    phx-value-event="delete_user"
                    phx-value-id={user.id}
                    phx-value-title={gettext("Delete User")}
                    phx-value-message={gettext("Delete user \"%{name}\"? This cannot be undone.", name: user.username)}
                    phx-value-label={gettext("Delete")}
                  >
                    {gettext("Delete")}
                  </.ink_button>
                <% end %>
              </div>
            </div>
            <%= if perm_open do %>
              <div class="mt-3 pt-3 border-t border-fg/10">
                <.permissions_panel
                  id_scope="mobile"
                  user={user}
                  libraries={@libraries}
                  user_permissions={@user_permissions}
                  saved_permissions={@saved_permissions}
                />
              </div>
            <% end %>
          </div>
        <% end %>
      </div>

      <%!-- Desktop table — hidden below sm --%>
      <div class="hidden sm:block bg-surface rounded-lg ring-1 ring-edge overflow-hidden">
        <table class="w-full text-sm">
          <thead>
            <tr class="border-b border-fg/10">
              <th class="px-4 py-3 text-left text-[10px] font-bold tracking-[0.18em] uppercase text-muted">
                {gettext("Username")}
              </th>
              <th class="px-4 py-3 text-left text-[10px] font-bold tracking-[0.18em] uppercase text-muted">
                {gettext("Email")}
              </th>
              <th class="px-4 py-3 text-left text-[10px] font-bold tracking-[0.18em] uppercase text-muted">
                {gettext("Role")}
              </th>
              <th class="hidden md:table-cell px-4 py-3 text-left text-[10px] font-bold tracking-[0.18em] uppercase text-muted">
                {gettext("Last seen")}
              </th>
              <th class="px-4 py-3"><span class="sr-only">{gettext("Actions")}</span></th>
            </tr>
          </thead>
          <tbody>
            <%= for user <- @users do %>
              <% perm_open = @selected_perm_user_id == user.id %>
              <tr class="border-b border-fg/10">
                <td class="px-4 py-3 text-fg">{user.username}</td>
                <td class="px-4 py-3 text-muted">{user.email}</td>
                <td class="px-4 py-3">
                  <span class={[
                    "px-2 py-0.5 rounded text-xs font-medium",
                    if(user.role == :admin,
                      do: "bg-accent/15 text-accent",
                      else: "bg-raised text-muted"
                    )
                  ]}>
                    {role_label(user.role)}
                  </span>
                </td>
                <td class="hidden md:table-cell px-4 py-3 text-muted text-xs">
                  <.local_time
                    :if={user.last_seen_at}
                    id={"user-seen-#{user.id}"}
                    value={user.last_seen_at}
                    format="datetime"
                  />
                  <span :if={!user.last_seen_at}>{gettext("Never")}</span>
                </td>
                <td class="px-4 py-3 text-right">
                  <div class="flex items-center gap-3 justify-end">
                    <%= if user.role != :admin do %>
                      <button
                        phx-click="show_user_permissions"
                        phx-value-id={user.id}
                        class={[
                          "text-xs transition-colors",
                          if(perm_open,
                            do: "text-accent hover:text-accent",
                            else: "text-muted hover:text-fg"
                          )
                        ]}
                      >
                        {gettext("Permissions")}
                      </button>
                    <% end %>
                    <%= if user.id != @current_user.id do %>
                      <.ink_button
                        variant="danger"
                        size="md"
                        phx-click="show_confirm"
                        phx-value-event="delete_user"
                        phx-value-id={user.id}
                        phx-value-title={gettext("Delete User")}
                        phx-value-message={gettext("Delete user \"%{name}\"? This cannot be undone.", name: user.username)}
                        phx-value-label={gettext("Delete")}
                      >
                        {gettext("Delete")}
                      </.ink_button>
                    <% end %>
                  </div>
                </td>
              </tr>
              <%= if perm_open do %>
                <tr class="border-b border-fg/10 bg-canvas">
                  <td colspan="99" class="px-4 py-4">
                    <.permissions_panel
                      id_scope="desktop"
                      user={user}
                      libraries={@libraries}
                      user_permissions={@user_permissions}
                      saved_permissions={@saved_permissions}
                    />
                  </td>
                </tr>
              <% end %>
            <% end %>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp role_label(:admin), do: gettext("Admin")
  defp role_label(:user), do: gettext("User")

  # The panel is drawn in both the phone list and the table; ids carry which.
  attr(:id_scope, :string, required: true)
  attr(:user, :any, required: true)
  attr(:libraries, :any, required: true)
  attr(:user_permissions, :any, required: true)
  attr(:saved_permissions, :any, required: true)

  defp permissions_panel(assigns) do
    assigns = assign(assigns, :age_ratings, @age_ratings)

    ~H"""
    <div class="space-y-2">
      <p class="text-xs font-medium text-muted uppercase tracking-wide mb-3">
        {gettext("Library Access for %{name}", name: @user.username)}
      </p>
      <form
        id={"#{@id_scope}-share-permission-form-#{@user.id}"}
        phx-change="set_can_share"
        class="flex flex-wrap items-center gap-3 justify-between py-2 px-3 rounded-lg bg-surface border border-edge"
      >
        <input type="hidden" name="user_id" value={@user.id} />
        <div class="min-w-0">
          <p class="text-sm text-fg">{gettext("Share links")}</p>
          <p class="text-xs text-muted">
            {gettext("Temporary download links to books they may download, for people without an account")}
          </p>
        </div>
        <div class="flex items-center gap-3">
          <span :if={MapSet.member?(@saved_permissions, "#{@user.id}-share")} class="text-xs text-success font-medium">
            ✓ {gettext("Saved")}
          </span>
          <.checkbox name="can_share" checked={@user.can_share} class="text-xs! text-muted!">
            {gettext("Can share")}
          </.checkbox>
        </div>
      </form>
      <%= if @libraries == [] do %>
        <p class="text-sm text-muted">{gettext("No libraries configured.")}</p>
      <% else %>
        <%= for lib <- @libraries do %>
          <% perm = Map.get(@user_permissions, lib.id)
          saved = MapSet.member?(@saved_permissions, "#{@user.id}-#{lib.id}")
          current_rating = if perm, do: perm.max_age_rating, else: :unknown
          rating_opts = Enum.map(@age_ratings, &{Formatters.format_age_rating(&1), &1}) %>
          <form
            id={"#{@id_scope}-permission-form-#{@user.id}-#{lib.id}"}
            phx-change="set_permission"
            class="flex flex-wrap items-center gap-3 justify-between py-2 px-3 rounded-lg bg-surface border border-edge"
          >
            <input type="hidden" name="user_id" value={@user.id} />
            <input type="hidden" name="library_id" value={lib.id} />
            <div class="min-w-0">
              <p class="text-sm text-fg">{lib.name}</p>
              <p class="text-xs text-muted truncate">{lib.root_path}</p>
            </div>
            <div class="flex flex-wrap items-center gap-3">
              <%= if saved do %>
                <span class="text-xs text-success font-medium">✓ {gettext("Saved")}</span>
              <% end %>
              <label class="flex items-center gap-2 cursor-pointer text-xs text-muted">
                <input
                  type="checkbox"
                  name="can_read"
                  value="true"
                  checked={perm != nil && perm.can_read}
                  class="ink-check"
                /> {gettext("Can read")}
              </label>
              <label class="flex items-center gap-2 cursor-pointer text-xs text-muted">
                <input
                  type="checkbox"
                  name="can_download"
                  value="true"
                  checked={perm != nil && perm.can_download}
                  class="ink-check"
                /> {gettext("Can download")}
              </label>
              <div class="w-40">
                <.ink_select
                  id={"#{@id_scope}-rating-#{@user.id}-#{lib.id}"}
                  name="max_age_rating"
                  label={gettext("Maximum age rating")}
                  variant="field"
                  size="sm"
                  value={current_rating}
                  options={rating_opts}
                />
              </div>
              <label
                class={[
                  "flex items-center gap-2 text-xs",
                  if(current_rating == :unknown,
                    do: "text-muted cursor-not-allowed",
                    else: "text-muted cursor-pointer"
                  )
                ]}
                title={gettext("Unrated books are shown under an age limit unless this is checked")}
              >
                <input
                  type="checkbox"
                  name="hide_unrated"
                  value="true"
                  checked={perm != nil && perm.hide_unrated}
                  disabled={current_rating == :unknown}
                  class="ink-check"
                /> {gettext("Hide unrated")}
              </label>
            </div>
          </form>
        <% end %>
      <% end %>
    </div>
    """
  end
end
