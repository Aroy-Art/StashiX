# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.AdminLive do
  use StashixWeb, :live_view

  alias Stashix.{Accounts, Library}
  alias StashixWeb.AdminLive.{Cleanup, Libraries, Publishers, Shares, Users}

  on_mount {StashixWeb.Live.Hooks, :require_admin}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       admin_sidebar: true,
       user_form: to_form(%{"email" => "", "username" => "", "password" => "", "role" => "user"}),
       library_form: to_form(%{"name" => "", "root_path" => ""}),
       errors: %{},
       show_user_form: false,
       show_library_form: false,
       library_form_calibre: false,
       library_users: [],
       editing_library_id: nil,
       deleted_books: [],
       deleted_series: [],
       selected_books: MapSet.new(),
       selected_series: MapSet.new(),
       pending_confirm: nil,
       scanning_libraries: MapSet.new(),
       file_watcher_status: :idle,
       sources_ready: false,
       publishers: [],
       all_publishers: [],
       publishers_with_aliases: [],
       alias_source_id: nil,
       alias_target_id: nil,
       alias_source_query: "",
       alias_target_query: "",
       alias_pending: false,
       publisher_tab: "aliases",
       pub_vis_search: "",
       pub_vis_page: 1,
       pub_vis_publishers: [],
       pub_vis_total: 0,
       pub_vis_stats: %{},
       users: [],
       libraries: [],
       selected_perm_user_id: nil,
       user_permissions: %{},
       saved_permissions: MapSet.new(),
       shares: []
     )}
  end

  @impl true
  def handle_params(params, uri, socket) do
    # Share links (Shares tab) use the address the page was opened on.
    base_url = %{URI.parse(uri) | path: nil, query: nil, fragment: nil} |> URI.to_string()
    {:noreply, socket |> assign(:base_url, base_url) |> apply_action(socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    push_navigate(socket, to: ~p"/admin/users")
  end

  defp apply_action(socket, :users, _params) do
    socket
    |> assign(:page_title, gettext("Admin · Users"))
    |> assign(:users, Accounts.list_users())
    |> assign(:libraries, Library.list_libraries(%{role: :admin}))
  end

  defp apply_action(socket, :libraries, _params) do
    socket
    |> assign(:page_title, gettext("Admin · Libraries"))
    |> assign(:libraries, Library.list_libraries(%{role: :admin}))
    # Who a Calibre library's read status column belongs to.
    |> assign(:library_users, Accounts.list_users())
    |> assign(:file_watcher_status, Stashix.Scanner.FileWatcher.status())
    |> assign(:sources_ready, Stashix.Metadata.Sources.any_ready?())
  end

  defp apply_action(socket, :cleanup, _params) do
    socket
    |> assign(:page_title, gettext("Admin · Cleanup"))
    |> assign(:deleted_books, Library.list_all_deleted_books())
    |> assign(:deleted_series, Library.list_all_deleted_series())
    |> assign(:selected_books, MapSet.new())
    |> assign(:selected_series, MapSet.new())
    |> assign_unused_thumbnails()
  end

  defp apply_action(socket, :publishers, params) do
    tab =
      if Map.get(params, "tab") in ["aliases", "visibility"], do: params["tab"], else: "aliases"

    socket
    |> assign(:page_title, gettext("Admin · Publishers"))
    |> assign(:publisher_tab, tab)
    |> assign(:publishers, Library.list_publishers(Stashix.Library.Access.all()))
    |> assign(:publishers_with_aliases, Library.list_publishers_with_aliases())
    |> load_vis_publishers()
  end

  defp apply_action(socket, :shares, _params) do
    socket
    |> assign(:page_title, gettext("Admin · Shares"))
    |> assign(:shares, Stashix.Shares.list_active())
  end

  defp load_vis_publishers(socket) do
    search = socket.assigns[:pub_vis_search] || ""
    page = socket.assigns[:pub_vis_page] || 1
    {pubs, total} = Library.list_all_publishers_admin(search: search, page: page, limit: 50)
    stats = Library.publisher_stats(Stashix.Library.Access.all(), Enum.map(pubs, & &1.id))

    socket
    |> assign(:pub_vis_publishers, pubs)
    |> assign(:pub_vis_total, total)
    |> assign(:pub_vis_stats, stats)
  end

  @impl true
  def handle_event("toggle_user_form", _params, socket) do
    {:noreply, update(socket, :show_user_form, &(!&1))}
  end

  def handle_event("toggle_library_form", _params, socket) do
    {:noreply, update(socket, :show_library_form, &(!&1))}
  end

  def handle_event(
        "create_user",
        %{"email" => email, "username" => username, "password" => password, "role" => role},
        socket
      ) do
    case Accounts.create_user(%{
           email: email,
           username: username,
           password: password,
           role: role
         }) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> assign(:show_user_form, false)
         |> put_flash(:info, gettext("User created"))}

      {:error, changeset} ->
        errors = Ecto.Changeset.traverse_errors(changeset, &translate_error/1)
        {:noreply, assign(socket, :errors, errors)}
    end
  end

  def handle_event("delete_user", %{"id" => id}, socket) do
    if id == socket.assigns.current_user.id do
      {:noreply, put_flash(socket, :error, gettext("Cannot delete yourself"))}
    else
      user = Accounts.get_user!(id)

      case Accounts.delete_user(user) do
        {:ok, _} -> {:noreply, assign(socket, :users, Accounts.list_users())}
        {:error, :last_admin} -> {:noreply, put_flash(socket, :error, gettext("Cannot delete the last admin"))}
        {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Could not delete user"))}
      end
    end
  end

  def handle_event(
        "create_library",
        %{"name" => name, "root_path" => root_path} = params,
        socket
      ) do
    calibre? = params["calibre"] == "true" and Stashix.Calibre.Snapshot.calibre_library?(root_path)

    attrs =
      if calibre?,
        do: %{name: name, root_path: root_path, kind: "books", source: "calibre"},
        else: %{name: name, root_path: root_path, kind: params["kind"] || "comics"}

    case Library.create_library(attrs) do
      {:ok, lib} ->
        # A Calibre library has nothing to show until its first sync.
        if calibre?, do: Stashix.Scanner.scan_library(lib.id)

        {:noreply,
         socket
         |> assign(:libraries, Library.list_libraries(%{role: :admin}))
         |> assign(show_library_form: false, library_form_calibre: false)
         |> put_flash(:info, gettext("Library created"))}

      {:error, changeset} ->
        errors = Ecto.Changeset.traverse_errors(changeset, &translate_error/1)
        message = errors |> Enum.flat_map(fn {field, msgs} -> Enum.map(msgs, &"#{field}: #{&1}") end) |> Enum.join("; ")

        {:noreply,
         socket
         |> assign(:errors, errors)
         |> put_flash(:error, gettext("Could not create library: %{reason}", reason: message))}
    end
  end

  def handle_event("library_form_change", params, socket) do
    path = String.trim(params["root_path"] || "")
    {:noreply, assign(socket, :library_form_calibre, path != "" and Stashix.Calibre.Snapshot.calibre_library?(path))}
  end

  def handle_event("delete_library", %{"id" => id}, socket) do
    library = Library.get_library!(id)
    Library.delete_library(library)

    {:noreply,
     socket
     |> assign(:libraries, Library.list_libraries(%{role: :admin}))
     |> put_flash(:info, gettext("Library \"%{name}\" and all its content deleted", name: library.name))}
  end

  def handle_event("scan_library", %{"id" => id}, socket) do
    Stashix.Scanner.scan_library(id)
    {:noreply, update(socket, :scanning_libraries, &MapSet.put(&1, id))}
  end

  def handle_event("force_scan_library", %{"id" => id}, socket) do
    Stashix.Scanner.scan_library(id, true)
    {:noreply, update(socket, :scanning_libraries, &MapSet.put(&1, id))}
  end

  def handle_event("match_library_metadata", %{"id" => id}, socket) do
    case Stashix.Metadata.enqueue_library(id) do
      {:ok, _} ->
        {:noreply,
         put_flash(socket, :info, gettext("Metadata matching queued — follow progress in Admin · Metadata · Jobs"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not queue metadata matching"))}
    end
  end

  def handle_event("backfill_blurhashes", _params, socket) do
    Stashix.Scanner.backfill_blurhashes()

    {:noreply, put_flash(socket, :info, gettext("Blurhash backfill started — check server logs for progress"))}
  end

  def handle_event("edit_library", %{"id" => id}, socket) do
    {:noreply, assign(socket, :editing_library_id, id)}
  end

  def handle_event("cancel_edit_library", _params, socket) do
    {:noreply, assign(socket, :editing_library_id, nil)}
  end

  def handle_event("save_calibre_settings", %{"_id" => id} = params, socket) do
    library = Library.get_library!(id)

    settings =
      Map.merge(library.calibre_settings || %{}, %{
        "read_user_id" => params["read_user_id"] || "",
        "read_column" => params["read_column"] || ""
      })

    case Library.update_library(library, %{calibre_settings: settings}) do
      {:ok, _} ->
        # The next sync applies the column; run it now.
        Stashix.Scanner.scan_library(id)

        {:noreply,
         socket
         |> assign(:libraries, Library.list_libraries(%{role: :admin}))
         |> assign(:editing_library_id, nil)
         |> put_flash(:info, gettext("Library settings saved"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save the library settings"))}
    end
  end

  def handle_event("save_standalone_folders", %{"_id" => id, "standalone_folders" => raw} = params, socket) do
    library = Library.get_library!(id)
    folders = raw |> String.split("\n") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
    attrs = %{standalone_folders: folders, kind: params["kind"] || library.kind}

    case Library.update_library(library, attrs) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:libraries, Library.list_libraries(%{role: :admin}))
         |> assign(:editing_library_id, nil)
         |> put_flash(:info, gettext("Library settings saved"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to save"))}
    end
  end

  def handle_event("show_confirm", params, socket) do
    confirm = %{
      title: params["title"],
      message: params["message"],
      confirm_label: params["label"] || gettext("Confirm"),
      event: params["event"],
      event_params: Map.take(params, ["ids", "id"])
    }

    {:noreply, assign(socket, :pending_confirm, confirm)}
  end

  def handle_event("cancel_confirm", _params, socket) do
    {:noreply, assign(socket, :pending_confirm, nil)}
  end

  def handle_event("confirm_action", _params, socket) do
    %{event: event, event_params: params} = socket.assigns.pending_confirm
    socket = assign(socket, :pending_confirm, nil)
    handle_event(event, params, socket)
  end

  def handle_event("remove_unused_thumbnails", _params, socket) do
    {count, bytes} = Stashix.Health.remove_unused_thumbnails()

    {:noreply,
     socket
     |> assign_unused_thumbnails()
     |> put_flash(
       :info,
       ngettext("Removed 1 picture (%{size}).", "Removed %{count} pictures (%{size}).", count,
         size: Stashix.Formatters.format_bytes(bytes)
       )
     )}
  end

  def handle_event("toggle_book", %{"id" => id}, socket) do
    selected =
      if MapSet.member?(socket.assigns.selected_books, id),
        do: MapSet.delete(socket.assigns.selected_books, id),
        else: MapSet.put(socket.assigns.selected_books, id)

    {:noreply, assign(socket, :selected_books, selected)}
  end

  def handle_event("toggle_series", %{"id" => id}, socket) do
    selected =
      if MapSet.member?(socket.assigns.selected_series, id),
        do: MapSet.delete(socket.assigns.selected_series, id),
        else: MapSet.put(socket.assigns.selected_series, id)

    {:noreply, assign(socket, :selected_series, selected)}
  end

  def handle_event("select_all_books", _params, socket) do
    all_ids = Enum.map(socket.assigns.deleted_books, & &1.id) |> MapSet.new()
    selected = if socket.assigns.selected_books == all_ids, do: MapSet.new(), else: all_ids
    {:noreply, assign(socket, :selected_books, selected)}
  end

  def handle_event("select_all_series", _params, socket) do
    all_ids = Enum.map(socket.assigns.deleted_series, & &1.id) |> MapSet.new()
    selected = if socket.assigns.selected_series == all_ids, do: MapSet.new(), else: all_ids
    {:noreply, assign(socket, :selected_series, selected)}
  end

  def handle_event("batch_restore_books", _params, socket) do
    ids = MapSet.to_list(socket.assigns.selected_books)
    Library.batch_restore_books(ids)

    {:noreply,
     socket
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> assign(:selected_books, MapSet.new())
     |> put_flash(:info, ngettext("1 book restored", "%{count} books restored", length(ids)))}
  end

  def handle_event("batch_purge_books", _params, socket) do
    ids = MapSet.to_list(socket.assigns.selected_books)
    Library.batch_purge_books(ids)

    {:noreply,
     socket
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> assign(:selected_books, MapSet.new())
     |> put_flash(:info, ngettext("1 book permanently deleted", "%{count} books permanently deleted", length(ids)))}
  end

  def handle_event("batch_restore_series", _params, socket) do
    ids = MapSet.to_list(socket.assigns.selected_series)
    Library.batch_restore_series(ids)

    {:noreply,
     socket
     |> assign(:deleted_series, Library.list_all_deleted_series())
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> assign(:selected_series, MapSet.new())
     |> assign(:selected_books, MapSet.new())
     |> put_flash(:info, ngettext("1 series restored", "%{count} series restored", length(ids)))}
  end

  def handle_event("batch_purge_series", _params, socket) do
    ids = MapSet.to_list(socket.assigns.selected_series)
    Library.batch_purge_series(ids)

    {:noreply,
     socket
     |> assign(:deleted_series, Library.list_all_deleted_series())
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> assign(:selected_series, MapSet.new())
     |> assign(:selected_books, MapSet.new())
     |> put_flash(:info, ngettext("1 series permanently deleted", "%{count} series permanently deleted", length(ids)))}
  end

  def handle_event("purge_book", %{"id" => id}, socket) do
    book = Library.get_book!(id)
    Library.purge_book(book)

    {:noreply,
     socket
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> put_flash(:info, gettext("Book permanently deleted"))}
  end

  def handle_event("purge_series", %{"id" => id}, socket) do
    series = Library.get_series!(id)
    Library.purge_series(series)

    {:noreply,
     socket
     |> assign(:deleted_series, Library.list_all_deleted_series())
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> put_flash(:info, gettext("Series permanently deleted"))}
  end

  def handle_event("restore_book", %{"id" => id}, socket) do
    book = Library.get_book!(id)
    Library.restore_book(book)

    {:noreply,
     socket
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> put_flash(:info, gettext("Book restored"))}
  end

  def handle_event("restore_series", %{"id" => id}, socket) do
    series = Library.get_series!(id)
    Library.restore_series(series)

    {:noreply,
     socket
     |> assign(:deleted_series, Library.list_all_deleted_series())
     |> assign(:deleted_books, Library.list_all_deleted_books())
     |> put_flash(:info, gettext("Series and its books restored"))}
  end

  def handle_event("set_can_share", %{"user_id" => user_id} = params, socket) do
    user = Accounts.get_user!(user_id)

    case Accounts.set_can_share(user, params["can_share"] == "true") do
      {:ok, _} ->
        key = "#{user_id}-share"
        Process.send_after(self(), {:clear_saved_perm, key}, 3000)

        {:noreply,
         socket
         |> assign(:users, Accounts.list_users())
         |> update(:saved_permissions, &MapSet.put(&1, key))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to update permission"))}
    end
  end

  def handle_event("revoke_share", %{"id" => id}, socket) do
    case Stashix.Shares.revoke(socket.assigns.current_user, id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:shares, Stashix.Shares.list_active())
         |> put_flash(:info, gettext("Share link revoked"))}

      {:error, _} ->
        {:noreply, assign(socket, :shares, Stashix.Shares.list_active())}
    end
  end

  def handle_event("set_share_download", %{"id" => id, "allow" => allow}, socket) do
    socket =
      case Stashix.Shares.set_allow_download(socket.assigns.current_user, id, allow == "true") do
        {:ok, _} ->
          socket

        {:error, :forbidden} ->
          put_flash(socket, :error, gettext("The link's creator can't download from this library."))

        {:error, _} ->
          put_flash(socket, :error, gettext("Could not change the link"))
      end

    {:noreply, assign(socket, :shares, Stashix.Shares.list_active())}
  end

  def handle_event("show_user_permissions", %{"id" => id}, socket) do
    if socket.assigns.selected_perm_user_id == id do
      {:noreply, assign(socket, selected_perm_user_id: nil, user_permissions: %{})}
    else
      permissions = Library.list_user_permissions(id)
      {:noreply, assign(socket, selected_perm_user_id: id, user_permissions: permissions)}
    end
  end

  def handle_event(
        "set_permission",
        %{"user_id" => user_id, "library_id" => library_id} = params,
        socket
      ) do
    can_read = Map.get(params, "can_read") == "true"
    max_age_rating = Map.get(params, "max_age_rating", "unknown")
    hide_unrated = Map.get(params, "hide_unrated") == "true"
    can_download = Map.get(params, "can_download") == "true"

    attrs = %{
      user_id: user_id,
      library_id: library_id,
      can_read: can_read,
      max_age_rating: max_age_rating,
      hide_unrated: hide_unrated,
      can_download: can_download
    }

    case Library.set_library_permission(attrs) do
      {:ok, _} ->
        permissions = Library.list_user_permissions(user_id)
        key = "#{user_id}-#{library_id}"
        Process.send_after(self(), {:clear_saved_perm, key}, 3000)

        {:noreply,
         socket
         |> assign(:user_permissions, permissions)
         |> update(:saved_permissions, &MapSet.put(&1, key))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to update permission"))}
    end
  end

  def handle_event("pub_vis_search", params, socket) do
    q = Map.get(params, "q") || Map.get(params, "value", "")

    {:noreply,
     socket
     |> assign(:pub_vis_search, q)
     |> assign(:pub_vis_page, 1)
     |> load_vis_publishers()}
  end

  def handle_event("pub_vis_page", %{"page" => page}, socket) do
    {:noreply,
     socket
     |> assign(:pub_vis_page, String.to_integer(page))
     |> load_vis_publishers()}
  end

  def handle_event("set_alias_source", %{"id" => id}, socket) do
    {:noreply, assign(socket, alias_source_id: id, alias_source_query: "", alias_pending: false)}
  end

  def handle_event("set_alias_target", %{"id" => id}, socket) do
    {:noreply, assign(socket, alias_target_id: id, alias_target_query: "", alias_pending: false)}
  end

  def handle_event("clear_alias_source", _params, socket) do
    {:noreply, assign(socket, alias_source_id: nil, alias_source_query: "", alias_pending: false)}
  end

  def handle_event("clear_alias_target", _params, socket) do
    {:noreply, assign(socket, alias_target_id: nil, alias_target_query: "", alias_pending: false)}
  end

  def handle_event("alias_source_input", %{"key" => "Enter", "value" => q}, socket) do
    result =
      socket.assigns.publishers
      |> Enum.filter(&String.contains?(String.downcase(&1.name), String.downcase(q)))
      |> List.first()

    case result do
      nil ->
        {:noreply, socket}

      pub ->
        {:noreply, assign(socket, alias_source_id: pub.id, alias_source_query: "", alias_pending: false)}
    end
  end

  def handle_event("alias_source_input", %{"value" => q}, socket) do
    {:noreply, assign(socket, alias_source_query: q, alias_source_id: nil)}
  end

  def handle_event("alias_target_input", %{"key" => "Enter", "value" => q}, socket) do
    result =
      socket.assigns.publishers
      |> Enum.reject(&(&1.id == socket.assigns.alias_source_id))
      |> Enum.filter(&String.contains?(String.downcase(&1.name), String.downcase(q)))
      |> List.first()

    case result do
      nil ->
        {:noreply, socket}

      pub ->
        {:noreply, assign(socket, alias_target_id: pub.id, alias_target_query: "", alias_pending: false)}
    end
  end

  def handle_event("alias_target_input", %{"value" => q}, socket) do
    {:noreply, assign(socket, alias_target_query: q, alias_target_id: nil)}
  end

  def handle_event("preview_alias", _params, socket) do
    {:noreply, assign(socket, :alias_pending, true)}
  end

  def handle_event("cancel_alias", _params, socket) do
    {:noreply, assign(socket, alias_pending: false)}
  end

  def handle_event("confirm_set_alias", _params, socket) do
    %{alias_source_id: alias_id, alias_target_id: master_id} = socket.assigns
    alias_pub = Enum.find(socket.assigns.publishers, &(&1.id == alias_id))
    master_pub = Enum.find(socket.assigns.publishers, &(&1.id == master_id))

    case Library.set_publisher_alias(alias_id, master_id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(
           publishers: Library.list_publishers(Stashix.Library.Access.all()),
           publishers_with_aliases: Library.list_publishers_with_aliases(),
           alias_source_id: nil,
           alias_target_id: nil,
           alias_pending: false
         )
         |> put_flash(
           :info,
           gettext("\"%{alias}\" is now an alias for \"%{master}\"", alias: alias_pub.name, master: master_pub.name)
         )}

      {:error, :same_publisher} ->
        {:noreply, put_flash(socket, :error, gettext("A publisher cannot alias itself"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to set alias"))}
    end
  end

  def handle_event("toggle_publisher_hidden", %{"id" => id}, socket) do
    case Library.toggle_publisher_hidden(id) do
      {:ok, pub} ->
        publishers = Library.list_publishers(Stashix.Library.Access.all())

        {:noreply,
         socket
         |> assign(publishers: publishers)
         |> load_vis_publishers()
         |> put_flash(
           :info,
           if(pub.hidden,
             do: gettext("\"%{name}\" hidden", name: pub.name),
             else: gettext("\"%{name}\" visible", name: pub.name)
           )
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to update publisher"))}
    end
  end

  def handle_event("remove_alias", %{"id" => id}, socket) do
    pub = Enum.find(socket.assigns.publishers_with_aliases, &(&1.id == id))

    case Library.remove_publisher_alias(id) do
      {:ok, _} ->
        publishers = Library.list_publishers(Stashix.Library.Access.all())
        publishers_with_aliases = Library.list_publishers_with_aliases()

        {:noreply,
         socket
         |> assign(publishers: publishers, publishers_with_aliases: publishers_with_aliases)
         |> put_flash(:info, gettext("Removed alias \"%{name}\"", name: pub && pub.name))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to remove alias"))}
    end
  end

  @impl true
  def handle_info({:scan_progress, %{library_id: id, done: true}}, socket) do
    # A Calibre sync's outcome is on the library row.
    {:noreply,
     socket
     |> update(:scanning_libraries, &MapSet.delete(&1, id))
     |> assign(:libraries, Library.list_libraries(%{role: :admin}))}
  end

  def handle_info({:scan_progress, %{library_id: id, scanned: s, total: t}}, socket) do
    {:noreply,
     update(socket, :scanning_libraries, fn libs ->
       if t > 0 and s < t, do: MapSet.put(libs, id), else: libs
     end)}
  end

  def handle_info({:clear_saved_perm, key}, socket) do
    {:noreply, update(socket, :saved_permissions, &MapSet.delete(&1, key))}
  end

  def handle_info({:book_added, _}, socket), do: {:noreply, socket}
  def handle_info({:cover_updated, _}, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.confirm_dialog confirm={@pending_confirm} />
    <.page wide>
      <Users.tab
        :if={@live_action == :users}
        current_user={@current_user}
        libraries={@libraries}
        saved_permissions={@saved_permissions}
        selected_perm_user_id={@selected_perm_user_id}
        show_user_form={@show_user_form}
        user_permissions={@user_permissions}
        users={@users}
      />
      <Libraries.tab
        :if={@live_action == :libraries}
        editing_library_id={@editing_library_id}
        libraries={@libraries}
        scanning_libraries={@scanning_libraries}
        show_library_form={@show_library_form}
        library_form_calibre={@library_form_calibre}
        library_users={@library_users}
        file_watcher_status={@file_watcher_status}
        sources_ready={@sources_ready}
      />
      <Cleanup.tab
        :if={@live_action == :cleanup}
        deleted_books={@deleted_books}
        deleted_series={@deleted_series}
        selected_books={@selected_books}
        selected_series={@selected_series}
        unused_thumbnails={@unused_thumbnails}
      />
      <Publishers.tab
        :if={@live_action == :publishers}
        alias_pending={@alias_pending}
        alias_source_id={@alias_source_id}
        alias_source_query={@alias_source_query}
        alias_target_id={@alias_target_id}
        alias_target_query={@alias_target_query}
        pub_vis_page={@pub_vis_page}
        pub_vis_publishers={@pub_vis_publishers}
        pub_vis_search={@pub_vis_search}
        pub_vis_stats={@pub_vis_stats}
        pub_vis_total={@pub_vis_total}
        publisher_tab={@publisher_tab}
        publishers={@publishers}
        publishers_with_aliases={@publishers_with_aliases}
      />
      <Shares.tab :if={@live_action == :shares} shares={@shares} base_url={@base_url} />
    </.page>
    """
  end

  defp assign_unused_thumbnails(socket) do
    unused = Stashix.Health.unused_thumbnails()
    assign(socket, :unused_thumbnails, {length(unused), unused |> Enum.map(&elem(&1, 1)) |> Enum.sum()})
  end
end
