# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.AdminMetadataLive do
  @moduledoc "Admin · Metadata: source plugins, match settings, review queue and jobs."
  use StashixWeb, :live_view

  alias Stashix.{Library, Metadata, Settings}
  alias Stashix.Metadata.Sources
  alias Stashix.Metadata.Format.ComicInfo
  import StashixWeb.DialogHistory
  import StashixWeb.MetadataComponents, only: [needs_sources: 1]

  on_mount {StashixWeb.Live.Hooks, :require_admin}

  @job_refresh_ms 3_000
  @retry_check_ms 1_500
  @retry_note_ms 6_000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Metadata.subscribe_admin()

    {:ok,
     socket
     |> track_dialogs(~w(identify))
     |> assign(
       admin_sidebar: true,
       sources: [],
       testing: MapSet.new(),
       saved: MapSet.new(),
       cache_count: 0,
       settings: Settings.metadata(),
       reviews: [],
       review_count: Metadata.count_reviews(),
       identify_review: nil,
       retrying: %{},
       retried: %{},
       retry_timer: nil,
       job_counts: %{},
       libraries: [],
       summary_cleanup: nil,
       refresh_timer: nil
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :metadata_sources, _params) do
    socket
    |> assign(page_title: gettext("Admin · Metadata"))
    |> load_sources()
  end

  defp apply_action(socket, :metadata_settings, _params) do
    assign(socket, page_title: gettext("Admin · Metadata Settings"), settings: Settings.metadata())
  end

  defp apply_action(socket, :metadata_review, params) do
    socket = assign(socket, page_title: gettext("Admin · Metadata Review")) |> load_reviews()

    case params["identify"] do
      nil ->
        assign(socket, identify_review: nil)

      id ->
        review = Metadata.get_review!(id)
        if review.status == "pending", do: assign(socket, identify_review: review), else: socket
    end
  end

  defp apply_action(socket, :metadata_jobs, _params) do
    socket
    |> assign(
      page_title: gettext("Admin · Metadata Jobs"),
      libraries: Library.list_libraries(%{role: :admin}),
      sources_ready: Sources.any_ready?(),
      summary_cleanup: nil
    )
    |> load_jobs()
  end

  defp load_sources(socket), do: assign(socket, sources: Sources.list())

  defp load_reviews(socket),
    do: assign(socket, reviews: Metadata.list_reviews(), review_count: Metadata.count_reviews())

  defp load_jobs(socket) do
    if socket.assigns.refresh_timer, do: Process.cancel_timer(socket.assigns.refresh_timer)

    timer =
      if connected?(socket) and socket.assigns.live_action == :metadata_jobs,
        do: Process.send_after(self(), :refresh_jobs, @job_refresh_ms)

    assign(socket, job_counts: Metadata.job_counts(), cache_count: Metadata.cache_count(), refresh_timer: timer)
  end

  defp schedule_retry_check(%{assigns: %{retrying: retrying, retry_timer: nil}} = socket) when retrying != %{},
    do: assign(socket, retry_timer: Process.send_after(self(), :check_retries, @retry_check_ms))

  defp schedule_retry_check(socket), do: socket

  defp source_row(socket, key), do: Enum.find(socket.assigns.sources, &(&1.config.source_key == key))

  # ── Sources ─────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("toggle_source", %{"key" => key, "field" => "enabled"}, socket) do
    %{config: row} = source_row(socket, key)

    case Sources.set_enabled(row, not row.enabled) do
      {:ok, _} ->
        {:noreply, load_sources(socket)}

      {:error, :untested} ->
        {:noreply, put_flash(socket, :error, gettext("Test the connection successfully before enabling this source"))}
    end
  end

  def handle_event("toggle_source", %{"key" => key, "field" => "auto_apply"}, socket) do
    %{config: row} = source_row(socket, key)
    {:ok, _} = Sources.update(row, %{"auto_apply" => not row.auto_apply})
    {:noreply, socket |> load_sources() |> mark_saved(key)}
  end

  def handle_event("move_source", %{"key" => key, "dir" => dir}, socket) do
    Sources.move(key, if(dir == "up", do: :up, else: :down))
    {:noreply, load_sources(socket)}
  end

  # Auto-saved on every (debounced) form change.
  def handle_event("autosave_source", %{"key" => key} = params, socket) do
    %{config: row} = source_row(socket, key)

    attrs = %{
      "config" => Map.get(params, "config", %{}),
      "rate_limit_per_minute" => pos_int(params["rate_limit_per_minute"]),
      "request_interval_ms" =>
        case Float.parse(params["request_interval_s"] || "") do
          {secs, _} when secs > 0 -> round(secs * 1000)
          _ -> nil
        end,
      "endpoint_limit_per_hour" => pos_int(params["endpoint_limit_per_hour"])
    }

    case Sources.update(row, attrs) do
      {:ok, updated} ->
        limits = [:rate_limit_per_minute, :request_interval_ms, :endpoint_limit_per_hour]

        if Map.take(updated, limits) != Map.take(row, limits),
          do: Stashix.Metadata.RateLimiter.reset(key)

        {:noreply, socket |> load_sources() |> mark_saved(key)}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Could not save: %{errors}", errors: inspect(changeset.errors)))}
    end
  end

  def handle_event("test_source", %{"key" => key}, socket) do
    pid = self()

    Task.start(fn ->
      Metadata.test_source(key)
      send(pid, {:source_tested, key})
    end)

    {:noreply, update(socket, :testing, &MapSet.put(&1, key))}
  end

  # ── Settings ────────────────────────────────────────────────────────────────

  def handle_event("save_settings", %{"settings" => s}, socket) do
    value = %{
      "auto_match_threshold" => percent(s["auto_match_threshold"], 90),
      "auto_match_margin" => percent(s["auto_match_margin"], 10),
      "overwrite_mode" => if(s["overwrite_mode"] == "fill", do: "fill", else: "replace"),
      "write_to_files" => s["write_to_files"] == "true",
      "write_comicinfo" => s["write_comicinfo"] == "true",
      "comicinfo_version" =>
        if(s["comicinfo_version"] in ComicInfo.versions(),
          do: s["comicinfo_version"],
          else: ComicInfo.default_version()
        ),
      "cache_search_hours" => non_neg(s["cache_search_hours"], 24),
      "cache_detail_days" => non_neg(s["cache_detail_days"], 30)
    }

    {:ok, _} = Settings.put("metadata", value)
    {:noreply, socket |> assign(settings: Settings.metadata()) |> mark_saved("settings")}
  end

  # ── Review ──────────────────────────────────────────────────────────────────

  def handle_event("skip_review", %{"id" => id}, socket) do
    id |> Metadata.get_review!() |> Metadata.skip_review()
    {:noreply, load_reviews(socket)}
  end

  def handle_event("retry_review", %{"id" => id}, socket) do
    if Map.has_key?(socket.assigns.retrying, id) do
      {:noreply, socket}
    else
      review = Metadata.get_review!(id)

      {:ok, job} =
        cond do
          review.book_id -> Metadata.enqueue_book(review.book_id)
          review.series_id -> Metadata.enqueue_series(review.series_id)
        end

      {:noreply,
       socket
       |> update(:retrying, &Map.put(&1, id, job.id))
       |> update(:retried, &Map.delete(&1, id))
       |> schedule_retry_check()}
    end
  end

  def handle_event("close_identify_dialog", _params, socket) do
    {:noreply, close_dialog(socket, ~p"/admin/metadata/review")}
  end

  # ── Jobs ────────────────────────────────────────────────────────────────────

  def handle_event("match_library", %{"id" => id, "all" => all}, socket) do
    {:ok, _} = Metadata.enqueue_library(id, skip_matched: all != "true")
    {:noreply, socket |> load_jobs() |> put_flash(:info, gettext("Library queued for metadata matching"))}
  end

  def handle_event("retry_failed", _params, socket) do
    Metadata.retry_failed_jobs()
    {:noreply, load_jobs(socket)}
  end

  def handle_event("clear_cache", _params, socket) do
    n = Metadata.clear_cache()
    images = Stashix.Metadata.ImageProxy.clear()

    {:noreply,
     socket
     |> load_jobs()
     |> put_flash(
       :info,
       gettext("Cleared %{responses} cached responses and %{images} images", responses: n, images: images)
     )}
  end

  def handle_event("cancel_pending", _params, socket) do
    Metadata.cancel_pending_jobs()
    {:noreply, load_jobs(socket)}
  end

  def handle_event("preview_summary_cleanup", _params, socket) do
    {:noreply, assign(socket, summary_cleanup: Metadata.summary_cleanup_preview())}
  end

  def handle_event("cancel_summary_cleanup", _params, socket) do
    {:noreply, assign(socket, summary_cleanup: nil)}
  end

  def handle_event("run_summary_cleanup", _params, socket) do
    %{books: books, series: series} = Metadata.clean_summaries()

    {:noreply,
     socket
     |> assign(summary_cleanup: nil)
     |> load_jobs()
     |> put_flash(:info, gettext("Cleaned %{books} book and %{series} series summaries", books: books, series: series))}
  end

  defp mark_saved(socket, key) do
    Process.send_after(self(), {:clear_saved, key}, 2_000)
    update(socket, :saved, &MapSet.put(&1, key))
  end

  defp non_neg(v, default) do
    case Integer.parse(to_string(v)) do
      {n, _} when n >= 0 -> n
      _ -> default
    end
  end

  defp pos_int(v) do
    case Integer.parse(v || "") do
      {n, _} when n > 0 -> n
      _ -> nil
    end
  end

  defp percent(v, default) do
    case Float.parse(to_string(v)) do
      {f, _} -> min(max(f, 0.0), 100.0) / 100
      :error -> default / 100
    end
  end

  @impl true
  def handle_info({:clear_saved, key}, socket), do: {:noreply, update(socket, :saved, &MapSet.delete(&1, key))}

  def handle_info({:source_tested, key}, socket) do
    {:noreply, socket |> update(:testing, &MapSet.delete(&1, key)) |> load_sources()}
  end

  def handle_info({:metadata_event, _event}, socket) do
    socket =
      case socket.assigns.live_action do
        :metadata_review -> load_reviews(socket)
        _ -> assign(socket, review_count: Metadata.count_reviews())
      end

    {:noreply, socket}
  end

  def handle_info({:identify_applied, _kind, _id}, socket) do
    {:noreply, socket |> put_flash(:info, gettext("Metadata applied")) |> close_dialog(~p"/admin/metadata/review")}
  end

  # Poll the retried match jobs rather than wait on review events: a job that
  # fails, or rewrites an unchanged review, would otherwise spin forever.
  def handle_info(:check_retries, socket) do
    %{retrying: retrying} = socket.assigns
    finished = retrying |> Map.values() |> Metadata.finished_jobs()
    done = for {review_id, job_id} <- retrying, state = finished[job_id], into: %{}, do: {review_id, state}

    socket = assign(socket, retry_timer: nil, retrying: Map.drop(retrying, Map.keys(done)))

    socket =
      if done == %{} do
        socket
      else
        socket = load_reviews(socket)
        pending = MapSet.new(socket.assigns.reviews, & &1.id)

        notes =
          for {id, state} <- done, MapSet.member?(pending, id), into: %{} do
            Process.send_after(self(), {:clear_retried, id}, @retry_note_ms)
            {id, if(state in ~w(retryable discarded cancelled), do: :failed, else: :unmatched)}
          end

        update(socket, :retried, &Map.merge(&1, notes))
      end

    {:noreply, schedule_retry_check(socket)}
  end

  def handle_info({:clear_retried, id}, socket), do: {:noreply, update(socket, :retried, &Map.delete(&1, id))}

  def handle_info(:refresh_jobs, socket) do
    if socket.assigns.live_action == :metadata_jobs,
      do: {:noreply, load_jobs(socket)},
      else: {:noreply, assign(socket, refresh_timer: nil)}
  end

  # Scan progress from the sidebar hooks' subscriptions
  def handle_info({:scan_progress, _}, socket), do: {:noreply, socket}
  def handle_info({:book_added, _}, socket), do: {:noreply, socket}
  def handle_info({:cover_updated, _}, socket), do: {:noreply, socket}

  # ── Render ──────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <.page wide>
      <.display_heading level={1} class="text-4xl!">{gettext("Metadata")}</.display_heading>

      <.tabs label={gettext("Metadata sections")}>
        <:tab patch={~p"/admin/metadata"} active={@live_action == :metadata_sources}>{gettext("Sources")}</:tab>
        <:tab patch={~p"/admin/metadata/settings"} active={@live_action == :metadata_settings}>{gettext("Settings")}</:tab>
        <:tab patch={~p"/admin/metadata/review"} active={@live_action == :metadata_review} count={@review_count}>
          {gettext("Review")}
        </:tab>
        <:tab patch={~p"/admin/metadata/jobs"} active={@live_action == :metadata_jobs}>{gettext("Jobs")}</:tab>
      </.tabs>

      <%= if @live_action == :metadata_sources do %>
        <.sources_tab sources={@sources} testing={@testing} saved={@saved} />
      <% end %>

      <%= if @live_action == :metadata_settings do %>
        <.settings_tab settings={@settings} saved={MapSet.member?(@saved, "settings")} />
      <% end %>

      <%= if @live_action == :metadata_review do %>
        <.review_tab reviews={@reviews} retrying={@retrying} retried={@retried} />
        <%= if @identify_review do %>
          <.live_component
            module={StashixWeb.IdentifyComponent}
            id="identify-review"
            target={@identify_review.book || @identify_review.series}
            review={@identify_review}
          />
        <% end %>
      <% end %>

      <%= if @live_action == :metadata_jobs do %>
        <.jobs_tab
          job_counts={@job_counts}
          libraries={@libraries}
          sources_ready={@sources_ready}
          cache_count={@cache_count}
          summary_cleanup={@summary_cleanup}
          write_to_files={@settings["write_to_files"]}
        />
      <% end %>
    </.page>
    """
  end

  attr :sources, :list
  attr :testing, :any
  attr :saved, :any

  defp sources_tab(assigns) do
    ~H"""
    <div class="space-y-4 max-w-3xl">
      <p class="text-sm text-muted">
        {gettext(
          "Sources are searched in priority order when matching automatically. Changes save automatically; credentials and cookies are stored encrypted. A source can be enabled once its connection test succeeds."
        )}
      </p>

      <%= for {%{module: mod, config: row}, idx} <- Enum.with_index(@sources) do %>
        <% configured = Sources.configured?(mod, row.config)
        values = row.config || %{}
        {default_n, default_ms} = mod.default_rate_limit() %>
        <div class={[
          "rounded-lg border p-5 space-y-4",
          if(row.enabled, do: "border-accent/40 bg-surface", else: "border-fg/10 bg-surface/60")
        ]}>
          <div class="flex items-start gap-3">
            <div class="flex flex-col gap-1 pt-0.5">
              <button
                phx-click="move_source"
                phx-value-key={row.source_key}
                phx-value-dir="up"
                disabled={idx == 0}
                class="text-muted hover:text-fg disabled:opacity-30"
                title={gettext("Higher priority")}
              >
                <.icon name="lucide-chevron-up" class="w-4 h-4" />
              </button>
              <button
                phx-click="move_source"
                phx-value-key={row.source_key}
                phx-value-dir="down"
                disabled={idx == length(@sources) - 1}
                class="text-muted hover:text-fg disabled:opacity-30"
                title={gettext("Lower priority")}
              >
                <.icon name="lucide-chevron-down" class="w-4 h-4" />
              </button>
            </div>
            <div class="flex-1 min-w-0">
              <div class="flex flex-wrap items-center gap-2">
                <h2 class="font-display font-black uppercase text-2xl leading-none text-fg">{mod.name()}</h2>
                <a
                  href={mod.homepage()}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="text-muted hover:text-fg-soft"
                  aria-label={gettext("%{source} website (opens in new tab)", source: mod.name())}
                >
                  <.icon name="lucide-external-link" class="w-3.5 h-3.5" />
                </a>
                <%= if not configured do %>
                  <span class="text-[10px] px-1.5 py-0.5 rounded bg-warn/15 text-warn">
                    {gettext("Needs configuration")}
                  </span>
                <% end %>
                <%= case row.last_test_status do %>
                  <% "ok" -> %>
                    <span
                      class="text-[10px] px-1.5 py-0.5 rounded bg-success/15 text-success"
                      title={to_string(row.last_tested_at)}
                    >
                      {gettext("Connection OK")}
                    </span>
                  <% "error" -> %>
                    <span class="text-[10px] px-1.5 py-0.5 rounded bg-danger/15 text-danger" title={row.last_test_message}>
                      {row.last_test_message}
                    </span>
                  <% _ -> %>
                <% end %>
              </div>
              <p class="text-sm text-muted mt-0.5">{mod.description()}</p>
            </div>
            <div class="flex flex-col items-end gap-2">
              <.source_toggle
                label={gettext("Enabled")}
                on={row.enabled}
                key={row.source_key}
                field="enabled"
                disabled={not row.enabled and row.last_test_status != "ok"}
                title={
                  if not row.enabled and row.last_test_status != "ok",
                    do: gettext("Test the connection first")
                }
              />
              <.source_toggle label={gettext("Auto-apply")} on={row.auto_apply} key={row.source_key} field="auto_apply" />
            </div>
          </div>

          <form
            id={"source-form-#{row.source_key}"}
            phx-change="autosave_source"
            phx-submit="autosave_source"
            class="grid grid-cols-1 sm:grid-cols-2 gap-3"
          >
            <input type="hidden" name="key" value={row.source_key} />
            <%= for field <- mod.config_schema() do %>
              <% value = Map.get(values, field.key)
              has_value = value not in [nil, ""]
              input_id = "config-#{mod.key()}-#{field.key}" %>
              <div class={if field.type == :cookies, do: "sm:col-span-2", else: ""}>
                <label
                  for={if field.type != :boolean, do: input_id}
                  class="block mb-1.5 text-[10px] font-bold tracking-[0.18em] uppercase text-fg-soft"
                >
                  {field.label}<span :if={Map.get(field, :required)} class="text-accent">*</span>
                </label>
                <%= case field.type do %>
                  <% :secret -> %>
                    <input
                      type="password"
                      id={input_id}
                      name={"config[#{field.key}]"}
                      value=""
                      autocomplete="new-password"
                      phx-debounce="blur"
                      placeholder={if has_value, do: gettext("•••••••• saved — leave blank to keep"), else: ""}
                      class={input_class()}
                    />
                  <% :cookies -> %>
                    <textarea
                      id={input_id}
                      name={"config[#{field.key}]"}
                      rows="3"
                      phx-debounce="blur"
                      placeholder={
                        if has_value, do: gettext("Cookies saved — leave blank to keep"), else: "name=value; other=value"
                      }
                      class={[input_class(), "font-mono text-xs"]}
                    ></textarea>
                  <% :boolean -> %>
                    <.ink_select
                      id={input_id}
                      name={"config[#{field.key}]"}
                      label={field.label}
                      variant="field"
                      value={to_string(value == true)}
                      options={[{gettext("Yes"), "true"}, {gettext("No"), "false"}]}
                    />
                  <% _ -> %>
                    <input
                      type={if field.type == :integer, do: "number", else: "text"}
                      id={input_id}
                      name={"config[#{field.key}]"}
                      value={value}
                      phx-debounce="600"
                      class={input_class()}
                    />
                <% end %>
                <p :if={Map.get(field, :help)} class="text-xs text-muted mt-1">{field.help}</p>
              </div>
            <% end %>
            <div :if={Sources.spaced?(mod)}>
              <label
                for={"request-interval-s-#{row.source_key}"}
                class="block mb-1.5 text-[10px] font-bold tracking-[0.18em] uppercase text-fg-soft"
              >{gettext("Min. seconds between requests")}</label>
              <input
                type="number"
                min="0.1"
                step="0.1"
                id={"request-interval-s-#{row.source_key}"}
                name="request_interval_s"
                value={row.request_interval_ms && row.request_interval_ms / 1000}
                phx-debounce="600"
                placeholder={gettext("Default: %{value}", value: default_ms / 1000)}
                class={input_class()}
              />
              <p class="text-xs text-muted mt-1">{gettext("Requests closer together than this risk a temporary block.")}</p>
            </div>
            <div :if={not Sources.spaced?(mod)}>
              <label
                for={"rate-limit-per-minute-#{row.source_key}"}
                class="block mb-1.5 text-[10px] font-bold tracking-[0.18em] uppercase text-fg-soft"
              >{gettext("Rate limit (requests / minute)")}</label>
              <input
                type="number"
                min="1"
                id={"rate-limit-per-minute-#{row.source_key}"}
                name="rate_limit_per_minute"
                value={row.rate_limit_per_minute}
                phx-debounce="600"
                placeholder={gettext("Default: %{value}", value: Float.round(default_n * 60_000 / default_ms, 1))}
                class={input_class()}
              />
            </div>
            <div :if={Sources.endpoint_limits?(mod)}>
              <label
                for={"endpoint-limit-per-hour-#{row.source_key}"}
                class="block mb-1.5 text-[10px] font-bold tracking-[0.18em] uppercase text-fg-soft"
              >{gettext("Requests per hour, per endpoint")}</label>
              <input
                type="number"
                min="1"
                id={"endpoint-limit-per-hour-#{row.source_key}"}
                name="endpoint_limit_per_hour"
                value={row.endpoint_limit_per_hour}
                phx-debounce="600"
                placeholder={gettext("Default: %{value}", value: mod.default_endpoint_limit_per_hour())}
                class={input_class()}
              />
              <p class="text-xs text-muted mt-1">
                {gettext("Each API endpoint (search, issues, issue, …) has its own quota.")}
              </p>
            </div>
            <div class="sm:col-span-2 flex items-center justify-end gap-3">
              <span
                :if={MapSet.member?(@saved, row.source_key)}
                class="inline-flex items-center gap-1 text-xs text-success"
              >
                <.icon name="lucide-check" class="w-3.5 h-3.5" /> {gettext("Saved")}
              </span>
              <span :if={not row.enabled and row.last_test_status != "ok"} class="text-xs text-muted">
                {gettext("Test the connection to enable")}
              </span>
              <.ink_button
                variant="ghost"
                size="md"
                type="button"
                phx-click="test_source"
                phx-value-key={row.source_key}
                disabled={MapSet.member?(@testing, row.source_key)}
              >
                <%= if MapSet.member?(@testing, row.source_key) do %>
                  <.icon name="lucide-loader-circle" class="w-3.5 h-3.5 animate-spin" /> {gettext("Testing…")}
                <% else %>
                  <.icon name="lucide-plug" class="w-3.5 h-3.5" /> {gettext("Test connection")}
                <% end %>
              </.ink_button>
            </div>
          </form>
        </div>
      <% end %>
    </div>
    """
  end

  attr :label, :string
  attr :on, :boolean
  attr :key, :string
  attr :field, :string
  attr :disabled, :boolean, default: false
  attr :title, :string, default: nil

  defp source_toggle(assigns) do
    ~H"""
    <.toggle
      on={@on}
      phx-click="toggle_source"
      phx-value-key={@key}
      phx-value-field={@field}
      disabled={@disabled}
      title={@title}
    >
      {@label}
    </.toggle>
    """
  end

  attr :settings, :map
  attr :saved, :boolean

  defp settings_tab(assigns) do
    ~H"""
    <form
      id="metadata-settings-form"
      phx-change="save_settings"
      phx-submit="save_settings"
      class="max-w-xl space-y-5"
    >
      <div class="grid grid-cols-2 gap-4">
        <.field
          :let={f}
          label={gettext("Auto-match threshold (%)")}
          hint={gettext("Minimum score to apply a match without review.")}
        >
          <.text_input
            type="number"
            min="0"
            max="100"
            name="settings[auto_match_threshold]"
            phx-debounce="600"
            value={round(@settings["auto_match_threshold"] * 100)}
            {f}
          />
        </.field>
        <.field
          :let={f}
          label={gettext("Required lead (%)")}
          hint={gettext("How far ahead of the runner-up the best match must be.")}
        >
          <.text_input
            type="number"
            min="0"
            max="100"
            name="settings[auto_match_margin]"
            phx-debounce="600"
            value={round(@settings["auto_match_margin"] * 100)}
            {f}
          />
        </.field>
      </div>

      <.field
        :let={f}
        label={gettext("When applying a match automatically")}
        hint={gettext("In the Identify dialog you can pick exactly which fields to overwrite.")}
        id="settings-overwrite-mode-field"
      >
        <.ink_select
          id="settings-overwrite-mode"
          name="settings[overwrite_mode]"
          label={gettext("When applying a match automatically")}
          variant="field"
          {f}
          value={@settings["overwrite_mode"]}
          options={[
            {gettext("Only fill empty fields"), "fill"},
            {gettext("Replace fields the source provides"), "replace"}
          ]}
        />
      </.field>

      <div class="grid grid-cols-2 gap-4">
        <.field label={gettext("Cache searches (hours)")}>
          <.text_input
            type="number"
            min="0"
            name="settings[cache_search_hours]"
            value={@settings["cache_search_hours"]}
            phx-debounce="600"
            aria-describedby="settings-cache-hint"
          />
        </.field>
        <.field label={gettext("Cache issue/series details (days)")}>
          <.text_input
            type="number"
            min="0"
            name="settings[cache_detail_days]"
            value={@settings["cache_detail_days"]}
            phx-debounce="600"
            aria-describedby="settings-cache-hint"
          />
        </.field>
        <p id="settings-cache-hint" class="col-span-2 text-xs text-muted -mt-2">
          {gettext("Source responses are cached to save API requests. 0 disables caching.")}
        </p>
      </div>

      <div class="space-y-2">
        <input type="hidden" name="settings[write_to_files]" value="false" />
        <label class="flex items-start gap-2 text-sm text-fg-soft">
          <input
            type="checkbox"
            name="settings[write_to_files]"
            value="true"
            checked={@settings["write_to_files"]}
            class="ink-check"
          />
          <span>
            {gettext("Write metadata to files")}
            <span class="block text-xs text-muted">
              <.rich_text text={
                gettext("CBZ files get MetronInfo.xml embedded; other formats get a %{sidecar} sidecar.",
                  sidecar: rich_marker("sidecar")
                )
              }>
                <:part name="sidecar"><code>{gettext("<book name>.xml")}</code></:part>
              </.rich_text>
            </span>
          </span>
        </label>
        <input type="hidden" name="settings[write_comicinfo]" value="false" />
        <label class="flex items-start gap-2 text-sm text-fg-soft">
          <input
            type="checkbox"
            name="settings[write_comicinfo]"
            value="true"
            checked={@settings["write_comicinfo"]}
            class="ink-check"
          />
          <span>
            {gettext("Add ComicInfo.xml to CBZ files that have none")}
            <span class="block text-xs text-muted">
              {gettext("For readers that don't understand MetronInfo. An existing ComicInfo.xml is always kept up to date.")}
            </span>
          </span>
        </label>
        <.field
          :let={f}
          label={gettext("ComicInfo version")}
          hint={
            gettext("2.1 is a draft that adds Translator, Tags, story arc numbers and GTIN; some readers only accept 2.0.")
          }
          id="settings-comicinfo-version-field"
        >
          <.ink_select
            id="settings-comicinfo-version"
            name="settings[comicinfo_version]"
            label={gettext("ComicInfo version")}
            variant="field"
            {f}
            value={@settings["comicinfo_version"]}
            options={[{gettext("2.0 (stable)"), "2.0"}, {gettext("2.1 (draft)"), "2.1"}, {"1.0", "1.0"}]}
          />
        </.field>
      </div>

      <p class="h-5 text-xs text-success">
        <span :if={@saved} class="inline-flex items-center gap-1">
          <.icon name="lucide-check" class="w-3.5 h-3.5" /> {gettext("Saved")}
        </span>
      </p>
    </form>
    """
  end

  attr :reviews, :list
  attr :retrying, :map
  attr :retried, :map

  defp review_tab(assigns) do
    ~H"""
    <div class="space-y-3">
      <%= if @reviews == [] do %>
        <p class="text-sm text-muted py-10 text-center">{gettext("Nothing to review.")}</p>
      <% end %>
      <%= for review <- @reviews do %>
        <% top = List.first(review.candidates) %>
        <div class="flex items-center gap-4 rounded-lg border border-edge bg-surface px-4 py-3">
          <div class="w-10 aspect-[2/3] rounded bg-raised overflow-hidden flex-shrink-0">
            <%= if review.book && review.book.cover do %>
              <img src={~p"/api/books/#{review.book.id}/cover?s=s"} alt="" class="w-full h-full object-cover" />
            <% end %>
          </div>
          <div class="min-w-0 flex-1">
            <%= if review.book do %>
              <.link navigate={~p"/book/#{slug_param(review.book)}"} class="text-sm text-fg hover:underline truncate block">
                {(review.book.series && "#{review.book.series.name} ") || ""}{if review.book.issue_number,
                  do: "##{Stashix.Metadata.Matcher.format_number(review.book.issue_number)}",
                  else: review.book.title}
              </.link>
            <% else %>
              <.link
                navigate={~p"/series/#{slug_param(review.series)}"}
                class="text-sm text-fg hover:underline truncate block"
              >
                {review.series.name} <span class="text-xs text-muted">{gettext("(series)")}</span>
              </.link>
            <% end %>
            <p class="text-xs text-muted truncate">
              <%= cond do %>
                <% review.error -> %>
                  <span class="text-danger">{review.error}</span>
                <% top -> %>
                  {ngettext(
                    "Best: %{title} · %{score}% · 1 candidate",
                    "Best: %{title} · %{score}% · %{count} candidates",
                    length(review.candidates),
                    title: top["title"] || top["series_name"],
                    score: round((top["score"] || 0) * 100)
                  )}
                <% true -> %>
                  {gettext("No candidates found")}
              <% end %>
            </p>
            <%= case @retried[review.id] do %>
              <% :unmatched -> %>
                <p class="text-xs text-warn">{gettext("Retried — still no confident match")}</p>
              <% :failed -> %>
                <p class="text-xs text-danger">{gettext("Match job failed — see the Jobs tab")}</p>
              <% nil -> %>
            <% end %>
            <%= if review.book && review.book.files != [] do %>
              <p class="text-[11px] text-muted font-mono truncate mt-0.5">
                {review.book.library.name <>
                  "/" <> Path.relative_to(List.first(review.book.files).path, review.book.library.root_path)}
              </p>
            <% end %>
          </div>
          <div class="flex gap-2 flex-shrink-0">
            <.link
              patch={~p"/admin/metadata/review?identify=#{review.id}"}
              class="px-3 py-1.5 text-sm rounded-lg bg-violet-600 hover:bg-violet-500 text-white"
            >
              {gettext("Identify")}
            </.link>
            <.ink_button
              variant="ghost"
              size="md"
              phx-click="retry_review"
              phx-value-id={review.id}
              aria-busy={to_string(Map.has_key?(@retrying, review.id))}
              class={Map.has_key?(@retrying, review.id) && "cursor-wait gap-1.5"}
            >
              <%= if Map.has_key?(@retrying, review.id) do %>
                <.icon name="lucide-refresh-cw" class="w-3.5 h-3.5 animate-spin" /> {gettext("Matching…")}
              <% else %>
                {gettext("Retry")}
              <% end %>
            </.ink_button>
            <.ink_button variant="ghost" size="md" phx-click="skip_review" phx-value-id={review.id}>
              {gettext("Skip")}
            </.ink_button>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  attr :job_counts, :map
  attr :libraries, :list
  attr :sources_ready, :boolean
  attr :cache_count, :integer
  attr :summary_cleanup, :map
  attr :write_to_files, :boolean

  defp jobs_tab(assigns) do
    ~H"""
    <div class="space-y-8 max-w-3xl">
      <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
        <%= for {queue, label} <- [{"metadata", gettext("Matching")}, {"metadata_write", gettext("File writes")}] do %>
          <% counts = Map.get(@job_counts, queue, %{}) %>
          <div class="rounded-lg border border-edge bg-surface p-4">
            <h3 class="text-sm font-semibold text-fg mb-3">{label}</h3>
            <dl class="grid grid-cols-3 gap-2 text-center">
              <%= for {state, name, color} <- [
                    {"available", gettext("Queued"), "text-fg-soft"},
                    {"executing", gettext("Running"), "text-accent"},
                    {"scheduled", gettext("Waiting"), "text-muted"},
                    {"completed", gettext("Done"), "text-success"},
                    {"retryable", gettext("Retrying"), "text-warn"},
                    {"discarded", gettext("Failed"), "text-danger"}
                  ] do %>
                <div class="rounded-lg bg-raised/50 py-2">
                  <dd class={["text-lg font-semibold", color]}>{Map.get(counts, state, 0)}</dd>
                  <dt class="text-[11px] text-muted">{name}</dt>
                </div>
              <% end %>
            </dl>
          </div>
        <% end %>
      </div>

      <div class="flex gap-2">
        <.ink_button variant="ghost" size="md" phx-click="retry_failed">
          {gettext("Retry failed")}
        </.ink_button>
        <.ink_button variant="danger" size="md" phx-click="cancel_pending">
          {gettext("Cancel queued")}
        </.ink_button>
        <.ink_button
          variant="ghost"
          size="md"
          phx-click="clear_cache"
          title={gettext("Delete cached source responses and images")}
        >
          {gettext("Clear cache (%{count})", count: @cache_count)}
        </.ink_button>
      </div>

      <div class="space-y-3">
        <h2 class="font-display font-black uppercase text-2xl leading-none text-fg">{gettext("Match a library")}</h2>
        <%= for lib <- @libraries do %>
          <div class="flex items-center justify-between rounded-lg border border-edge bg-surface px-4 py-3">
            <div>
              <p class="text-fg text-sm font-medium">{lib.name}</p>
              <p class="text-muted text-xs">{lib.root_path}</p>
            </div>
            <.needs_sources ready={@sources_ready} class="flex gap-2">
              <.ink_button
                size="md"
                phx-click="match_library"
                phx-value-id={lib.id}
                phx-value-all="false"
                disabled={!@sources_ready}
              >
                {gettext("Match unmatched")}
              </.ink_button>
              <.ink_button
                variant="ghost"
                size="md"
                phx-click="match_library"
                phx-value-id={lib.id}
                phx-value-all="true"
                disabled={!@sources_ready}
              >
                {gettext("Re-match all")}
              </.ink_button>
            </.needs_sources>
          </div>
        <% end %>
      </div>

      <div class="space-y-3">
        <h2 class="font-display font-black uppercase text-2xl leading-none text-fg">{gettext("Maintenance")}</h2>
        <div class="rounded-lg border border-edge bg-surface px-4 py-3 space-y-3">
          <div class="flex items-center justify-between gap-4">
            <div>
              <p class="text-fg text-sm font-medium">{gettext("Clean up summaries")}</p>
              <p class="text-muted text-xs">
                {gettext(
                  "Remove the \"List of covers and their creators\" table that older Comic Vine imports left at the end of summaries."
                )}
              </p>
            </div>
            <.ink_button :if={!@summary_cleanup} variant="ghost" size="md" phx-click="preview_summary_cleanup">
              {gettext("Preview cleanup")}
            </.ink_button>
          </div>

          <div :if={@summary_cleanup} id="summary-cleanup-preview" class="space-y-3 border-t border-fg/10 pt-3">
            <%= if @summary_cleanup.books + @summary_cleanup.series == 0 do %>
              <p class="text-sm text-muted">{gettext("Nothing to clean up. No summaries contain a cover table.")}</p>
              <.ink_button variant="ghost" size="md" phx-click="cancel_summary_cleanup">
                {gettext("Close")}
              </.ink_button>
            <% else %>
              <p class="text-sm text-fg-soft">
                <.rich_text text={
                  gettext(
                    "This will rewrite the summary of %{books} books and %{series} series. Only the cover table at the end is removed; the rest of each summary is kept.",
                    books: rich_marker("books"),
                    series: rich_marker("series")
                  )
                }>
                  <:part name="books"><span class="font-semibold text-fg">{@summary_cleanup.books}</span></:part>
                  <:part name="series"><span class="font-semibold text-fg">{@summary_cleanup.series}</span></:part>
                </.rich_text>
              </p>
              <p :if={@write_to_files and @summary_cleanup.books > 0} class="text-xs text-warn">
                {gettext("Writing metadata to files is on, so %{count} file writes will be queued.",
                  count: @summary_cleanup.books
                )}
              </p>
              <p :if={!@write_to_files} class="text-xs text-muted">
                {gettext("Writing metadata to files is off, so book files are not touched.")}
              </p>

              <div class="space-y-2">
                <%= for sample <- @summary_cleanup.samples do %>
                  <div class="rounded-lg bg-raised/50 p-3 text-xs space-y-1">
                    <p class="text-muted">
                      <span class="text-muted">{sample.kind}</span> · {sample.label || gettext("Untitled")}
                    </p>
                    <p class="text-fg-soft line-clamp-2">
                      {if sample.kept == "", do: gettext("(summary becomes empty)"), else: sample.kept}
                    </p>
                    <p class="text-danger line-through line-clamp-3">{sample.removed}</p>
                  </div>
                <% end %>
                <p
                  :if={@summary_cleanup.books + @summary_cleanup.series > length(@summary_cleanup.samples)}
                  class="text-xs text-muted"
                >
                  {gettext("Showing %{count} examples.", count: length(@summary_cleanup.samples))}
                </p>
              </div>

              <div class="flex gap-2">
                <.ink_button
                  size="md"
                  phx-click="run_summary_cleanup"
                >
                  {gettext("Clean %{count} summaries", count: @summary_cleanup.books + @summary_cleanup.series)}
                </.ink_button>
                <.ink_button variant="ghost" size="md" phx-click="cancel_summary_cleanup">
                  {gettext("Cancel")}
                </.ink_button>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
