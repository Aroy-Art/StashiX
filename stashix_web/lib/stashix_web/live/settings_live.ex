# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.SettingsLive do
  @moduledoc """
  A user's own settings, in tabs: UI (appearance), Personal (name and birth
  date), Security (email, password, sessions) and About (version, license and
  the source link the AGPL asks for).

  The Security forms post to `StashixWeb.SettingsController`, because they
  have to rewrite the session cookie; everything else is handled here.
  """
  use StashixWeb, :live_view

  import StashixWeb.DetailComponents

  alias Stashix.Accounts
  alias Stashix.Accounts.{Session, User}
  alias Stashix.Library

  on_mount {StashixWeb.Live.Hooks, :require_auth}

  @impl true
  def mount(_params, session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Settings"),
       preview_covers: preview_covers(socket),
       current_session_id: session["session_id"],
       sessions: [],
       app_passwords: [],
       new_app_password: nil,
       opds_url: nil
     )
     |> assign_profile_form(User.profile_changeset(socket.assigns.current_user, %{}))}
  end

  @impl true
  def handle_params(_params, uri, %{assigns: %{live_action: :security}} = socket) do
    # The address the browser used, so it is right behind a reverse proxy.
    opds_url = %{URI.parse(uri) | path: "/opds/v1.2/catalog", query: nil, fragment: nil} |> URI.to_string()

    {:noreply,
     socket
     |> assign(opds_url: opds_url, new_app_password: nil)
     |> assign_sessions()
     |> assign_app_passwords()}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def handle_event("set_ui", params, socket) do
    attrs = Map.take(params, Map.keys(User.ui_choices()))

    case Accounts.update_ui_settings(socket.assigns.current_user, attrs) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(current_user: user)
         |> StashixWeb.Live.Hooks.assign_sidebar_collections()
         |> StashixWeb.Live.Hooks.push_theme()}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("That is not one of the choices."))}
    end
  end

  # The locale is read on a full page load (StashixWeb.Locale), so reload.
  def handle_event("set_locale", %{"locale" => locale}, socket) do
    case Accounts.update_ui_settings(socket.assigns.current_user, %{"locale" => locale}) do
      {:ok, _user} -> {:noreply, redirect(socket, to: ~p"/settings")}
      {:error, _changeset} -> {:noreply, put_flash(socket, :error, gettext("That is not one of the choices."))}
    end
  end

  def handle_event("validate_profile", %{"profile" => params}, socket) do
    changeset = socket.assigns.current_user |> User.profile_changeset(params) |> Map.put(:action, :validate)
    {:noreply, assign_profile_form(socket, changeset)}
  end

  def handle_event("save_profile", %{"profile" => params}, socket) do
    case Accounts.update_profile(socket.assigns.current_user, params) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(current_user: user)
         |> assign_profile_form(User.profile_changeset(user, %{}))
         |> put_flash(:info, gettext("Profile saved."))}

      {:error, changeset} ->
        {:noreply, assign_profile_form(socket, changeset)}
    end
  end

  # The current session is left alone: ending it is what the sign-out menu is for.
  def handle_event("revoke_session", %{"id" => id}, socket) do
    if id != socket.assigns.current_session_id, do: Accounts.revoke_session(socket.assigns.current_user, id)
    {:noreply, assign_sessions(socket)}
  end

  # The new password is shown once, until the page is left.
  def handle_event("create_app_password", %{"name" => name}, socket) do
    case Accounts.create_app_password(socket.assigns.current_user, name) do
      {:ok, app_password, password} ->
        {:noreply,
         socket
         |> assign(new_app_password: %{name: app_password.name, password: password})
         |> assign_app_passwords()}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Give the app password a name (up to 80 characters)."))}
    end
  end

  def handle_event("delete_app_password", %{"id" => id}, socket) do
    Accounts.delete_app_password(socket.assigns.current_user, id)
    {:noreply, assign_app_passwords(socket)}
  end

  # Scan broadcasts reach every page through the sidebar subscriptions.
  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  # This browser first, then the rest as listed: most recently used first.
  defp assign_sessions(socket) do
    sessions =
      socket.assigns.current_user
      |> Accounts.list_sessions()
      |> Enum.sort_by(&(&1.id != socket.assigns.current_session_id))

    assign(socket, sessions: sessions)
  end

  defp assign_app_passwords(socket),
    do: assign(socket, app_passwords: Accounts.list_app_passwords(socket.assigns.current_user))

  defp assign_profile_form(socket, changeset), do: assign(socket, profile_form: to_form(changeset, as: :profile))

  # Real covers make the read-mark preview honest: one random book per choice,
  # the same one twice when the library only has one. Picked on the connected
  # mount only, so the covers do not change between the first paint and the
  # socket connecting.
  defp preview_covers(socket) do
    if connected?(socket) do
      case Library.random_cover_book_ids(socket.assigns.access, 2) do
        [] -> %{}
        [only] -> %{"check" => cover_path(only), "stamp" => cover_path(only)}
        [first, second] -> %{"check" => cover_path(first), "stamp" => cover_path(second)}
      end
    else
      %{}
    end
  end

  defp cover_path(book_id), do: ~p"/api/books/#{book_id}/cover"

  defp last_seen(%Session{last_seen_at: at}) do
    case DateTime.diff(DateTime.utc_now(), at, :minute) do
      minutes when minutes < 10 -> gettext("Active now")
      minutes when minutes < 60 -> gettext("Active %{count} min ago", count: minutes)
      minutes when minutes < 60 * 24 -> gettext("Active %{count} h ago", count: div(minutes, 60))
      minutes when minutes < 60 * 48 -> gettext("Active yesterday")
      minutes -> ngettext("Active 1 day ago", "Active %{count} days ago", div(minutes, 60 * 24))
    end
  end

  defp role_label(:admin), do: gettext("Admin")
  defp role_label(:user), do: gettext("User")

  defp stale?(%Session{last_seen_at: at}) do
    DateTime.diff(DateTime.utc_now(), at, :day) >= 30
  end

  defp field_error(form, field) do
    case form[field].errors do
      [error | _] ->
        translate_error(error)

      _ ->
        nil
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page>
      <.page_hero title={gettext("Settings")} eyebrow={@current_user.display_name || @current_user.username} />

      <.tabs label={gettext("Settings sections")}>
        <:tab patch={~p"/settings"} active={@live_action == :ui}>{gettext("UI")}</:tab>
        <:tab patch={~p"/settings/personal"} active={@live_action == :personal}>{gettext("Personal")}</:tab>
        <:tab patch={~p"/settings/security"} active={@live_action == :security}>{gettext("Security")}</:tab>
        <:tab patch={~p"/settings/about"} active={@live_action == :about}>{gettext("About")}</:tab>
      </.tabs>

      <.ui_tab :if={@live_action == :ui} current_user={@current_user} preview_covers={@preview_covers} />
      <.personal_tab :if={@live_action == :personal} form={@profile_form} current_user={@current_user} />
      <.security_tab
        :if={@live_action == :security}
        current_user={@current_user}
        sessions={@sessions}
        current_session_id={@current_session_id}
        app_passwords={@app_passwords}
        new_app_password={@new_app_password}
        opds_url={@opds_url}
      />
      <.about_tab :if={@live_action == :about} />
    </.page>
    """
  end

  attr :current_user, :map, required: true

  defp language_section(assigns) do
    assigns =
      assign(assigns,
        locale: User.locale(assigns.current_user),
        options: [{gettext("Automatic"), "auto"} | Enum.map(User.locales(), &{StashixWeb.Locale.name(&1), &1})]
      )

    ~H"""
    <.settings_row
      title={gettext("Language")}
      description={
        gettext("Automatic follows your browser's language. Saved to your account, so it follows you to other devices.")
      }
    >
      <.panel class="p-5 sm:p-6">
        <form id="ui-settings-locale" phx-change="set_locale" class="max-w-xs">
          <.ink_select
            id="ui-settings-locale-select"
            name="locale"
            value={@locale}
            options={@options}
            label={gettext("Language")}
            variant="field"
            align="start"
          />
        </form>
      </.panel>
    </.settings_row>
    """
  end

  attr :current_user, :map, required: true
  attr :preview_covers, :map, default: %{}

  defp ui_tab(assigns) do
    assigns =
      assign(assigns,
        theme: User.ui_setting(assigns.current_user, "theme"),
        read_mark: User.ui_setting(assigns.current_user, "read_mark"),
        extended_book_info: User.ui_setting(assigns.current_user, "extended_book_info"),
        data_saver: User.ui_setting(assigns.current_user, "data_saver"),
        kind_switcher: User.ui_setting(assigns.current_user, "kind_switcher"),
        card_actions: User.ui_setting(assigns.current_user, "card_actions"),
        collections_sidebar: User.ui_setting(assigns.current_user, "collections_sidebar"),
        home_collections: User.ui_setting(assigns.current_user, "home_collections")
      )

    ~H"""
    <div class="divide-y divide-fg/10">
      <.language_section current_user={@current_user} />

      <.settings_row
        title={gettext("Theme")}
        description={
          gettext(
            "System follows your device's light or dark setting. Saved to your account, so it follows you to other devices."
          )
        }
      >
        <.panel class="p-5 sm:p-6">
          <form id="ui-settings-theme" phx-change="set_ui" class="grid grid-cols-3 gap-3 sm:gap-4 max-w-xl">
            <label
              :for={
                {value, name, icon, scheme} <- [
                  {"system", gettext("System"), "lucide-monitor", "scheme-light-dark"},
                  {"light", gettext("Light"), "lucide-sun", "scheme-light"},
                  {"dark", gettext("Dark"), "lucide-moon", "scheme-dark"}
                ]
              }
              class="choice-card group relative block p-3 rounded-md bg-surface ring-1 ring-edge cursor-pointer transition-shadow"
            >
              <input type="radio" name="theme" value={value} checked={@theme == value} class="sr-only" />
              <%!-- A tiny page in that theme: canvas, a card and two lines of text. --%>
              <div class={[scheme, "pointer-events-none p-2 rounded-sm bg-canvas ring-1 ring-edge"]} aria-hidden="true">
                <div class="p-2 rounded-sm bg-surface ring-1 ring-edge space-y-1.5">
                  <div class="h-1.5 w-2/3 rounded-full bg-fg"></div>
                  <div class="h-1.5 w-1/2 rounded-full bg-muted"></div>
                  <div class="h-1.5 w-1/3 rounded-full bg-ink"></div>
                </div>
              </div>
              <p class="mt-2 flex items-center gap-1.5 font-display font-black uppercase text-xl leading-none text-fg">
                <.icon name={icon} class="w-4 h-4 text-muted" />{name}
              </p>
              <.sticker size="xs" tilt={false} class="choice-card-on absolute top-2 right-2">{gettext("On")}</.sticker>
            </label>
          </form>
        </.panel>
      </.settings_row>

      <.settings_row
        title={gettext("Comics / Books switcher")}
        description={
          gettext(
            "Where the switch between comics and books libraries sits. It only shows when you can read libraries of both kinds."
          )
        }
      >
        <.panel class="p-5 sm:p-6">
          <form id="ui-settings-kind-switcher" phx-change="set_ui" class="grid grid-cols-2 gap-3 sm:gap-4 max-w-md">
            <label
              :for={
                {value, name, blurb} <- [
                  {"sidebar", gettext("Sidebar"), gettext("At the top of the sidebar, under the logo.")},
                  {"top", gettext("Top bar"), gettext("A menu next to the search box, always in reach.")}
                ]
              }
              class="choice-card group relative block p-3 rounded-md bg-surface ring-1 ring-edge cursor-pointer transition-shadow"
            >
              <input type="radio" name="kind_switcher" value={value} checked={@kind_switcher == value} class="sr-only" />
              <%!-- A tiny app frame with the switcher marked in ink. --%>
              <div
                class="pointer-events-none flex h-16 rounded-sm bg-canvas ring-1 ring-edge overflow-hidden"
                aria-hidden="true"
              >
                <div class="w-1/3 p-1.5 space-y-1 border-r border-edge">
                  <div :if={value == "sidebar"} class="h-2 rounded-sm bg-ink"></div>
                  <div class="h-1 w-3/4 rounded-full bg-muted"></div>
                  <div class="h-1 w-2/3 rounded-full bg-muted"></div>
                  <div class="h-1 w-3/4 rounded-full bg-muted"></div>
                </div>
                <div class="flex-1">
                  <div class="flex items-center gap-1 h-4 px-1.5 bg-band">
                    <div :if={value == "top"} class="h-2 w-5 rounded-sm bg-ink"></div>
                    <div class="h-1.5 flex-1 rounded-full bg-fg/20"></div>
                  </div>
                </div>
              </div>
              <p class="mt-2 font-display font-black uppercase text-xl leading-none text-fg">{name}</p>
              <p class="mt-1 text-xs text-muted">{blurb}</p>
              <.sticker size="xs" tilt={false} class="choice-card-on absolute top-2 right-2">{gettext("On")}</.sticker>
            </label>
          </form>
        </.panel>
      </.settings_row>

      <.settings_row
        title={gettext("Read mark")}
        description={
          gettext("How a finished book is marked on its cover. Applies everywhere covers are shown, on this account only.")
        }
      >
        <.panel class="p-5 sm:p-6">
          <form id="ui-settings" phx-change="set_ui" class="grid grid-cols-2 gap-3 sm:gap-4 max-w-md">
            <label
              :for={
                {value, name, blurb} <- [
                  {"check", gettext("Tick"), gettext("A small green tick in the corner.")},
                  {"stamp", gettext("Stamp"), gettext("A READ stamp across the cover.")}
                ]
              }
              class="choice-card group relative block p-3 rounded-md bg-surface ring-1 ring-edge cursor-pointer transition-shadow"
            >
              <input type="radio" name="read_mark" value={value} checked={@read_mark == value} class="sr-only" />
              <div class="pointer-events-none" aria-hidden="true" inert>
                <.media_card
                  navigate="#"
                  title=""
                  cover_url={@preview_covers[value]}
                  size="m"
                  progress={1.0}
                  read_mark={value}
                  scope={"preview-#{value}"}
                />
              </div>
              <p class="mt-1 font-display font-black uppercase text-xl leading-none text-fg">{name}</p>
              <p class="mt-1 text-xs text-muted">{blurb}</p>
              <.sticker size="xs" tilt={false} class="choice-card-on absolute top-2 right-2">{gettext("On")}</.sticker>
            </label>
          </form>
        </.panel>
      </.settings_row>

      <.settings_row
        title={gettext("Card actions")}
        description={
          gettext(
            "How to reach the menu of a book or series card without a long press or a right click: with a button, or with the keyboard alone."
          )
        }
      >
        <.panel class="p-5 sm:p-6">
          <form id="ui-settings-card-actions" phx-change="set_ui" class="grid grid-cols-2 gap-3 sm:gap-4 max-w-md">
            <label
              :for={
                {value, name, blurb} <- [
                  {"button", gettext("Button"),
                   gettext("A round ⋯ button on the cover, shown when you hover or tab to the card.")},
                  {"hint", gettext("Keyboard"),
                   gettext("No button. Screen readers say to press Shift+F10 or the Menu key on a card.")}
                ]
              }
              class="choice-card group relative block p-3 rounded-md bg-surface ring-1 ring-edge cursor-pointer transition-shadow"
            >
              <input type="radio" name="card_actions" value={value} checked={@card_actions == value} class="sr-only" />
              <%!-- A tiny cover, with the button in its corner or a key below it. --%>
              <div class="pointer-events-none flex items-end gap-2 h-16" aria-hidden="true">
                <div class="relative w-10 h-full rounded-sm bg-canvas ring-1 ring-edge">
                  <div
                    :if={value == "button"}
                    class="absolute top-1 left-1 flex items-center justify-center w-4 h-4 rounded-full bg-raised ring-1 ring-ink"
                  >
                    <.icon name="lucide-ellipsis" class="w-3 h-3 text-ink" />
                  </div>
                </div>
                <span
                  :if={value == "hint"}
                  class="px-1.5 py-0.5 rounded-sm bg-canvas ring-1 ring-ink font-mono text-[10px] leading-none text-ink"
                >
                  ⇧F10
                </span>
              </div>
              <p class="mt-2 font-display font-black uppercase text-xl leading-none text-fg">{name}</p>
              <p class="mt-1 text-xs text-muted">{blurb}</p>
              <.sticker size="xs" tilt={false} class="choice-card-on absolute top-2 right-2">{gettext("On")}</.sticker>
            </label>
          </form>
        </.panel>
      </.settings_row>

      <.settings_row
        title={gettext("Book info")}
        description={gettext("Show file size and format on book and series pages. Off by default.")}
      >
        <.panel>
          <.setting_toggle
            id="ui-settings-extended"
            name="extended_book_info"
            checked={@extended_book_info == "on"}
            label={gettext("Show extended book info")}
            hint={gettext("Adds Format and Size to the facts under the title.")}
          />
          <div class="px-5 sm:px-6 py-4 border-t border-fg/10 bg-fg/[0.02] rounded-b-lg">
            <.eyebrow tone="muted" size="sm" class="mb-3">{gettext("Preview")}</.eyebrow>
            <.indicia>
              <:item label={gettext("Publisher")}>Image Comics</:item>
              <:item label={gettext("Format")} show={@extended_book_info == "on"}>CBZ</:item>
              <:item label={gettext("Size")} show={@extended_book_info == "on"}>47.3 MB</:item>
              <:item label={gettext("Language")}>{gettext("English")}</:item>
              <:item label={gettext("Age Rating")}>{gettext("Mature")}</:item>
            </.indicia>
          </div>
        </.panel>
      </.settings_row>

      <.settings_row
        title={gettext("Collections")}
        description={gettext("Where your collections show up besides their own page.")}
      >
        <.panel class="divide-y divide-fg/10">
          <.setting_toggle
            id="ui-settings-collections-sidebar"
            name="collections_sidebar"
            checked={@collections_sidebar == "on"}
            label={gettext("Collections in the sidebar")}
            hint={gettext("Lists your collections by name under Libraries, one click away.")}
          />
          <.setting_toggle
            id="ui-settings-home-collections"
            name="home_collections"
            checked={@home_collections == "on"}
            label={gettext("Collections on the home page")}
            hint={gettext("A shelf of your collections, most recently changed first. On by default.")}
          />
        </.panel>
      </.settings_row>

      <.settings_row title={gettext("Data saver")} description={gettext("For slow or metered connections.")}>
        <.panel>
          <.setting_toggle
            id="ui-settings-data-saver"
            name="data_saver"
            checked={@data_saver == "on"}
            label={gettext("Data saver")}
            hint={
              gettext(
                "Minimizes data usage by preventing automatic prefetching (e.g., upcoming reader pages and covers on hover)."
              )
            }
          />
        </.panel>
      </.settings_row>
    </div>
    """
  end

  # One on/off setting as a full-bleed panel row: label and hint on the left,
  # the checkbox on the right, the whole row clickable. Its own form, so each
  # change saves at once through `set_ui` with "on" or "off".
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :checked, :boolean, required: true
  attr :label, :string, required: true
  attr :hint, :string, default: nil

  defp setting_toggle(assigns) do
    ~H"""
    <form id={@id} phx-change="set_ui">
      <.checkbox
        name={@name}
        value="on"
        unchecked_value="off"
        checked={@checked}
        class="w-full flex-row-reverse justify-between gap-6 px-5 sm:px-6 py-3.5 hover:bg-fg/[0.02] transition-colors"
      >
        <span class="block min-w-0">
          <span class="block font-display font-bold uppercase text-lg leading-tight tracking-wide text-fg">
            {@label}
          </span>
          <span :if={@hint} class="block mt-0.5 text-sm text-muted text-pretty">{@hint}</span>
        </span>
      </.checkbox>
    </form>
    """
  end

  attr :form, :map, required: true
  attr :current_user, :map, required: true

  defp personal_tab(assigns) do
    ~H"""
    <div class="divide-y divide-fg/10">
      <.settings_row
        id="account-summary"
        title={gettext("Account")}
        description={gettext("Who you are signed in as. An admin sets your role.")}
      >
        <.panel variant="indicia">
          <div class="flex flex-col sm:flex-row sm:items-center gap-5 px-5 sm:px-6 py-5">
            <div class="flex items-center gap-4 min-w-0 sm:flex-1">
              <span
                class="flex items-center justify-center w-12 h-12 rounded-full bg-ink text-paper-ink font-display font-black text-2xl leading-none shrink-0"
                aria-hidden="true"
              >
                {user_initial(@current_user)}
              </span>
              <div class="min-w-0">
                <p class="font-display font-bold uppercase text-2xl leading-tight tracking-wide text-fg truncate">
                  {@current_user.display_name || @current_user.username}
                </p>
                <p class="text-sm text-muted truncate">@{@current_user.username}</p>
              </div>
            </div>
            <.stat_list class="shrink-0 sm:pl-6 sm:border-l sm:border-fg/10">
              <.stat label={gettext("Role")}>{role_label(@current_user.role)}</.stat>
              <.stat label={gettext("Member since")}>
                <.local_time id="member-since" value={@current_user.inserted_at} format="month_short" />
              </.stat>
            </.stat_list>
          </div>
          <div class="flex flex-col sm:flex-row sm:items-center justify-between gap-x-4 gap-y-1.5 px-5 sm:px-6 py-3.5 border-t border-fg/10">
            <p class="flex items-center gap-2 min-w-0 text-sm text-fg-soft">
              <.icon name="lucide-mail" class="w-4 h-4 shrink-0 text-muted" />
              <span class="font-semibold break-all">{@current_user.email}</span>
            </p>
            <p class="text-xs text-muted shrink-0">
              <.rich_text text={gettext("Email and password are under %{security}.", security: rich_marker("security"))}>
                <:part name="security">
                  <.link
                    patch={~p"/settings/security"}
                    class="underline underline-offset-4 hover:text-fg"
                  >{gettext("Security")}</.link>
                </:part>
              </.rich_text>
            </p>
          </div>
        </.panel>
      </.settings_row>

      <.settings_row title={gettext("About you")} description={gettext("How you appear across Stashix.")}>
        <.panel class="p-5 sm:p-6">
          <.form
            for={@form}
            id="profile-form"
            phx-change="validate_profile"
            phx-submit="save_profile"
            class="space-y-4"
          >
            <div class="grid gap-4 sm:grid-cols-2">
              <.field
                :let={f}
                label={gettext("Display name")}
                hint={gettext("Shown in the top bar instead of your username.")}
                error={field_error(@form, :display_name)}
              >
                <.text_input name="profile[display_name]" value={@form[:display_name].value} autocomplete="name" {f} />
              </.field>
              <.field
                :let={f}
                label={gettext("Username")}
                hint={gettext("What you sign in with.")}
                required
                error={field_error(@form, :username)}
              >
                <.text_input
                  name="profile[username]"
                  value={@form[:username].value}
                  required
                  autocomplete="username"
                  {f}
                />
              </.field>
            </div>
            <.field
              :let={f}
              label={gettext("Birth date")}
              error={field_error(@form, :birth_date)}
              class="sm:max-w-[calc(50%-0.5rem)]"
            >
              <.text_input type="date" name="profile[birth_date]" value={@form[:birth_date].value} {f} />
            </.field>
            <div class="pt-1">
              <.ink_button type="submit" size="md">{gettext("Save profile")}</.ink_button>
            </div>
          </.form>
        </.panel>
      </.settings_row>
    </div>
    """
  end

  defp user_initial(user) do
    name = user.display_name || user.username || ""
    String.upcase(String.first(name) || "?")
  end

  attr :current_user, :map, required: true
  attr :sessions, :list, required: true
  attr :current_session_id, :string, default: nil
  attr :app_passwords, :list, default: []
  attr :new_app_password, :map, default: nil
  attr :opds_url, :string, default: nil

  defp security_tab(assigns) do
    assigns = assign(assigns, csrf: Plug.CSRFProtection.get_csrf_token())

    ~H"""
    <div class="divide-y divide-fg/10">
      <.settings_row title={gettext("Password")} description={gettext("Changing it signs you out on every other device.")}>
        <.panel class="p-5 sm:p-6">
          <form id="password-form" method="post" action={~p"/settings/password"} class="space-y-4">
            <input type="hidden" name="_csrf_token" value={@csrf} />
            <.field label={gettext("Current password")} class="sm:max-w-[calc(50%-0.5rem)]">
              <.text_input type="password" name="current_password" required autocomplete="current-password" />
            </.field>
            <div class="grid gap-4 sm:grid-cols-2">
              <.field :let={f} label={gettext("New password")} hint={gettext("At least 8 characters.")}>
                <.text_input type="password" name="password" required minlength="8" autocomplete="new-password" {f} />
              </.field>
              <.field label={gettext("Repeat new password")}>
                <.text_input
                  type="password"
                  name="password_confirmation"
                  required
                  minlength="8"
                  autocomplete="new-password"
                />
              </.field>
            </div>
            <div class="pt-1">
              <.ink_button type="submit" size="md">{gettext("Change password")}</.ink_button>
            </div>
          </form>
        </.panel>
      </.settings_row>

      <.settings_row title={gettext("Email")}>
        <:note>
          <.rich_text text={gettext("Currently %{email}.", email: rich_marker("email"))}>
            <:part name="email"><span class="font-semibold text-fg-soft break-all">{@current_user.email}</span></:part>
          </.rich_text>
        </:note>
        <.panel class="p-5 sm:p-6">
          <form id="email-form" method="post" action={~p"/settings/email"} class="space-y-4">
            <input type="hidden" name="_csrf_token" value={@csrf} />
            <div class="grid gap-4 sm:grid-cols-2">
              <.field label={gettext("New email")}>
                <.text_input type="email" name="email" required autocomplete="email" />
              </.field>
              <.field label={gettext("Current password")}>
                <.text_input type="password" name="current_password" required autocomplete="current-password" />
              </.field>
            </div>
            <div class="pt-1">
              <.ink_button type="submit" size="md">{gettext("Change email")}</.ink_button>
            </div>
          </form>
        </.panel>
      </.settings_row>

      <.app_passwords_row app_passwords={@app_passwords} new_app_password={@new_app_password} opds_url={@opds_url} />

      <.connect_row :if={@opds_url} opds_url={@opds_url} username={@current_user.username} />

      <.settings_row title={gettext("Sessions")} description={gettext("Where this account is signed in.")}>
        <.panel>
          <ul :if={@sessions != []} id="sessions" class="divide-y divide-fg/10">
            <li
              :for={session <- @sessions}
              class={["flex items-center justify-between gap-3 px-5 sm:px-6 py-3.5", stale?(session) && "opacity-60"]}
            >
              <div class="flex items-center gap-3.5 min-w-0">
                <span class="hidden sm:flex items-center justify-center w-9 h-9 rounded-full bg-fg/5 text-fg-soft shrink-0">
                  <.icon name={session_icon(session)} class="w-4 h-4" />
                </span>
                <div class="min-w-0">
                  <p class={[
                    "font-display font-bold uppercase text-lg leading-tight tracking-wide truncate",
                    stale?(session) && "text-danger line-through decoration-danger/50",
                    !stale?(session) && "text-fg"
                  ]}>
                    {Session.device(session)}
                  </p>
                  <p class="text-xs text-muted">
                    {last_seen(session)} ·
                    <.rich_text text={gettext("signed in %{date}", date: rich_marker("date"))}>
                      <:part name="date">
                        <.local_time id={"session-#{session.id}-signed-in"} value={session.inserted_at} />
                      </:part>
                    </.rich_text>
                    <span :if={session.ip_address}>
                      · {gettext("IP:")}
                      <span
                        class="relative inline-block font-mono align-baseline cursor-pointer"
                        title={gettext("Show")}
                        phx-click={
                          JS.toggle_class("invisible", to: "#ip-mask-#{session.id}")
                          |> JS.toggle_class("opacity-0 pointer-events-none", to: "#ip-val-#{session.id}")
                        }
                      >
                        <span id={"ip-mask-#{session.id}"} class="blur-sm select-none">xxx.xxx.xxx.xxx</span>
                        <span id={"ip-val-#{session.id}"} class="absolute inset-0 opacity-0 pointer-events-none">{session.ip_address}</span>
                      </span>
                    </span>
                  </p>
                </div>
              </div>
              <.sticker :if={session.id == @current_session_id} size="xs" tilt={false} class="shrink-0 uppercase">
                {gettext("This one")}
              </.sticker>
              <.ink_button
                :if={session.id != @current_session_id}
                variant="ghost"
                size="md"
                class="shrink-0"
                phx-click="revoke_session"
                phx-value-id={session.id}
                aria-label={gettext("Sign out %{device}", device: Session.device(session))}
              >
                {gettext("Sign out")}
              </.ink_button>
            </li>
          </ul>
          <p :if={@sessions == []} id="sessions-empty" class="px-5 sm:px-6 py-5 text-sm text-faint">
            {gettext("None recorded yet. Sign-ins from before this list existed show up once they sign in again.")}
          </p>
          <form
            id="sessions-form"
            method="post"
            action={~p"/settings/sessions/revoke"}
            class="flex flex-col sm:flex-row sm:items-center justify-between gap-4 px-5 sm:px-6 py-4 border-t border-fg/10 bg-fg/[0.02] rounded-b-lg"
          >
            <input type="hidden" name="_csrf_token" value={@csrf} />
            <p class="text-sm text-muted max-w-sm">
              {gettext("Left a device signed in? This signs the account out of every browser and app except this one.")}
            </p>
            <.ink_button type="submit" size="md" variant="warning" class="shrink-0 self-start sm:self-auto">
              <.icon name="lucide-log-out" class="w-4 h-4" /> {gettext("Sign out everywhere else")}
            </.ink_button>
          </form>
        </.panel>
      </.settings_row>
    </div>
    """
  end

  defp session_icon(session) do
    device = Session.device(session)

    cond do
      device =~ ~r/android|iphone|ios|mobile/i -> "lucide-smartphone"
      device =~ ~r/ipad|tablet|kobo|koreader/i -> "lucide-tablet"
      true -> "lucide-monitor"
    end
  end

  # One block of the security tab: heading and explanation on the left, the
  # controls on the right. Stacks below `lg`.
  attr :id, :string, default: nil
  attr :title, :string, required: true
  attr :description, :string, default: nil
  slot :note, doc: "rich-text description, used instead of `description`"
  slot :inner_block, required: true

  defp settings_row(assigns) do
    ~H"""
    <section id={@id} class="grid gap-x-10 gap-y-4 py-8 first:pt-2 lg:grid-cols-[15rem_minmax(0,1fr)]">
      <div>
        <.display_heading size="panel" class="mb-2">{@title}</.display_heading>
        <p :if={@description} class="text-sm text-muted text-pretty">{@description}</p>
        <p :if={@note != []} class="text-sm text-muted text-pretty">{render_slot(@note)}</p>
      </div>
      <div class="min-w-0">{render_slot(@inner_block)}</div>
    </section>
    """
  end

  attr :app_passwords, :list, required: true
  attr :new_app_password, :map, default: nil
  attr :opds_url, :string, default: nil

  defp app_passwords_row(assigns) do
    ~H"""
    <.settings_row
      id="app-passwords"
      title={gettext("App passwords")}
      description={
        gettext(
          "Reading apps and devices (KOReader, a Kobo, Panels, Chunky and other OPDS readers) sign in with your user name and one of these, never your account password. Make one per app, so you can shut one out alone."
        )
      }
    >
      <.panel>
        <div :if={@new_app_password} class="px-5 sm:px-6 pt-5 sm:pt-6">
          <div id="new-app-password" class="p-4 rounded-md ring-1 ring-ink/60 bg-ink/10">
            <p class="mb-2 flex items-start gap-2 text-sm text-fg">
              <.icon name="lucide-key-round" class="w-4 h-4 mt-0.5 shrink-0 text-ink" />
              {gettext("Password for %{name}. Copy it now: it is not shown again.", name: @new_app_password.name)}
            </p>
            <.copy_input
              id="new-app-password-value"
              name="new_app_password"
              value={@new_app_password.password}
              label={gettext("App password")}
              named
            />
            <.field
              :let={f}
              :if={@opds_url}
              label={gettext("For a Kobo")}
              hint={
                gettext(
                  "On the Kobo, set api_endpoint in .kobo/Kobo/Kobo eReader.conf to this, then sync. Your Kobo account keeps working: store calls are passed on to Kobo."
                )
              }
              class="mt-3"
            >
              <.copy_input
                id="new-app-password-kobo"
                name="kobo_url"
                value={String.replace_suffix(@opds_url, "/opds/v1.2/catalog", "/kobo/" <> @new_app_password.password)}
                label={gettext("Kobo address")}
                describedby={f["aria-describedby"]}
              />
            </.field>
          </div>
        </div>

        <ul :if={@app_passwords != []} id="app-password-list" class="divide-y divide-fg/10">
          <li
            :for={p <- @app_passwords}
            id={"app-password-#{p.id}"}
            class="flex items-center justify-between gap-3 px-5 sm:px-6 py-3.5"
          >
            <div class="flex items-center gap-3.5 min-w-0">
              <span class="hidden sm:flex items-center justify-center w-9 h-9 rounded-full bg-fg/5 text-fg-soft shrink-0">
                <.icon name="lucide-key-round" class="w-4 h-4" />
              </span>
              <div class="min-w-0">
                <p class="font-display font-bold uppercase text-lg leading-tight tracking-wide truncate text-fg">
                  {p.name}
                </p>
                <p class="text-xs text-muted">
                  <.rich_text text={gettext("made %{date}", date: rich_marker("date"))}>
                    <:part name="date"><.local_time id={"app-password-#{p.id}-made"} value={p.inserted_at} /></:part>
                  </.rich_text>
                  ·
                  <%= if p.last_used_at do %>
                    <.rich_text text={gettext("last used %{date}", date: rich_marker("date"))}>
                      <:part name="date"><.local_time id={"app-password-#{p.id}-used"} value={p.last_used_at} /></:part>
                    </.rich_text>
                  <% else %>
                    {gettext("never used")}
                  <% end %>
                </p>
                <p :if={is_nil(p.koreader_key)} class="text-xs text-warn">
                  {gettext("Made before KOReader sync: make a new one for KOReader.")}
                </p>
              </div>
            </div>
            <.ink_button
              variant="ghost"
              size="md"
              class="shrink-0"
              phx-click="delete_app_password"
              phx-value-id={p.id}
              data-confirm={gettext("Revoke %{name}? That app will be signed out.", name: p.name)}
            >
              {gettext("Revoke")}
            </.ink_button>
          </li>
        </ul>

        <form
          id="app-password-form"
          phx-submit="create_app_password"
          class={[
            "flex flex-col sm:flex-row sm:items-end gap-3 px-5 sm:px-6 py-5",
            @app_passwords != [] && "border-t border-fg/10 bg-fg/[0.02] rounded-b-lg"
          ]}
        >
          <.field label={gettext("New app password for")} class="flex-1">
            <%!-- A new id per password makes LiveView replace the input, so it empties after Create. --%>
            <.text_input
              id={"app-password-name-#{length(@app_passwords)}"}
              name="name"
              required
              maxlength="80"
              placeholder={gettext("e.g. KOReader on Kobo")}
            />
          </.field>
          <.ink_button type="submit" size="md" class="shrink-0 self-start sm:self-auto">
            <.icon name="lucide-plus" class="w-4 h-4" /> {gettext("Create")}
          </.ink_button>
        </form>
      </.panel>
    </.settings_row>
    """
  end

  attr :opds_url, :string, required: true
  attr :username, :string, required: true

  defp connect_row(assigns) do
    assigns =
      assign(assigns,
        opds2_url: String.replace_suffix(assigns.opds_url, "/v1.2/catalog", "/v2/catalog"),
        koreader_url: String.replace_suffix(assigns.opds_url, "/opds/v1.2/catalog", "/koreader")
      )

    ~H"""
    <.settings_row
      title={gettext("Connect an app")}
      description={gettext("Addresses to paste into a reading app. Sign in with your user name and an app password.")}
    >
      <.panel>
        <dl class="divide-y divide-fg/10">
          <.address_item for="account-username" label={gettext("User name")}>
            <.copy_input id="account-username" name="username" value={@username} label={gettext("User name")} />
          </.address_item>
          <.address_item for="opds-url" label={gettext("OPDS catalog address")}>
            <.copy_input id="opds-url" name="opds_url" value={@opds_url} label={gettext("OPDS catalog address")} />
          </.address_item>
          <.address_item
            for="opds2-url"
            label={gettext("OPDS 2.0 catalog address")}
            hint={gettext("For apps built on Readium, such as Thorium.")}
          >
            <.copy_input
              id="opds2-url"
              name="opds2_url"
              value={@opds2_url}
              label={gettext("OPDS 2.0 catalog address")}
              hinted
            />
          </.address_item>
          <.address_item
            for="koreader-url"
            label={gettext("KOReader sync server")}
            hint={
              gettext("In KOReader: Progress sync, Custom sync server. Log in with the same user name and an app password.")
            }
          >
            <.copy_input
              id="koreader-url"
              name="koreader_url"
              value={@koreader_url}
              label={gettext("KOReader sync server")}
              hinted
            />
          </.address_item>
        </dl>
      </.panel>
    </.settings_row>
    """
  end

  attr :for, :string, required: true, doc: "id of the control the label names"
  attr :label, :string, required: true
  attr :hint, :string, default: nil
  slot :inner_block, required: true

  defp address_item(assigns) do
    ~H"""
    <div class="px-5 sm:px-6 py-3.5">
      <dt class="mb-1.5">
        <label for={@for}><.eyebrow tag="span" size="sm" tone="light">{@label}</.eyebrow></label>
      </dt>
      <dd>
        {render_slot(@inner_block)}
        <p :if={@hint} id={"#{@for}-hint"} class="mt-1.5 text-xs text-muted">{@hint}</p>
      </dd>
    </div>
    """
  end

  # Read-only value with a copy button beside it.
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :value, :string, required: true
  attr :label, :string, required: true, doc: "what is copied, for the copy button's name"
  attr :hinted, :boolean, default: false, doc: "an address_item hint describes it"
  attr :named, :boolean, default: false, doc: "no visible label: `label` names the box too"
  attr :describedby, :string, default: nil, doc: "id of the text describing it, e.g. a field's hint"

  defp copy_input(assigns) do
    ~H"""
    <div class="flex items-center gap-2">
      <.text_input
        id={@id}
        name={@name}
        value={@value}
        readonly
        mono
        onfocus="this.select()"
        aria-describedby={@describedby || (@hinted && "#{@id}-hint")}
        aria-label={@named && @label}
        class="flex-1 min-w-0"
      />
      <.icon_button
        id={"#{@id}-copy"}
        type="button"
        icon="lucide-copy"
        label={gettext("Copy %{name}", name: @label)}
        phx-hook="CopyValue"
        data-target={@id}
      />
    </div>
    """
  end

  defp about_tab(assigns) do
    assigns =
      assign(assigns,
        version: Application.spec(:stashix, :vsn),
        source_url: Application.fetch_env!(:stashix, :source_url)
      )

    ~H"""
    <div class="divide-y divide-fg/10">
      <.settings_row title={gettext("This server")} description={gettext("The StashiX build running here.")}>
        <.panel variant="indicia">
          <.stat_list class="px-5 sm:px-6 py-5">
            <.stat label={gettext("Version")}>{@version}</.stat>
            <.stat label={gettext("License")}>AGPL-3.0-or-later</.stat>
          </.stat_list>
        </.panel>
      </.settings_row>

      <.settings_row title={gettext("Source code")}>
        <:note>
          <.rich_text text={
            gettext(
              "StashiX is free software: you can redistribute and modify it under the terms of the %{license}, version 3 or later. The source code for this server is linked here.",
              license: rich_marker("license")
            )
          }>
            <:part name="license">
              <a
                href="https://www.gnu.org/licenses/agpl-3.0.html"
                target="_blank"
                rel="noopener noreferrer"
                class="underline underline-offset-4 decoration-fg/25 hover:text-fg hover:decoration-fg transition-colors"
              >{gettext("GNU Affero General Public License")}</a>
            </:part>
          </.rich_text>
        </:note>
        <.panel>
          <a
            id="source-link"
            href={@source_url}
            target="_blank"
            rel="noopener noreferrer"
            class="group flex items-center gap-3.5 px-5 sm:px-6 py-3.5 rounded-lg hover:bg-fg/5 transition-colors"
          >
            <span class="flex items-center justify-center w-9 h-9 rounded-full bg-fg/5 text-fg-soft shrink-0">
              <.icon name="lucide-code-xml" class="w-4 h-4" />
            </span>
            <span class="flex-1 min-w-0">
              <span class="block font-display font-bold uppercase text-lg leading-tight tracking-wide text-fg">
                {gettext("Browse the source")}
              </span>
              <span class="block text-xs text-muted break-all">{@source_url}</span>
            </span>
            <.icon
              name="lucide-arrow-up-right"
              class="w-4 h-4 shrink-0 text-muted group-hover:text-fg transition-colors"
            />
          </a>
        </.panel>
      </.settings_row>
    </div>
    """
  end
end
