# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.MixProject do
  use Mix.Project

  def project do
    [
      app: :stashix,
      version: "0.1.0",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      listeners: [Phoenix.CodeReloader],
      docs: docs(),
      package: package(),
      # File-only references in priv/gettext, so moving code around doesn't
      # make the .pot stale (CI runs gettext.extract --check-up-to-date).
      gettext: [write_reference_line_numbers: false]
    ]
  end

  defp package do
    [
      licenses: ["AGPL-3.0-or-later"]
    ]
  end

  defp docs do
    [
      main: "introduction",
      logo: "priv/static/images/logo.png",
      api_reference: false,
      before_closing_head_tag: fn
        :html ->
          """
          <style>
          .sidebar-projectInfo { flex-direction: column !important; align-items: flex-start !important; gap: 4px; }
          .sidebar-projectName { display: none !important; }
          .sidebar-projectImage { display: block !important; width: 100%; margin-bottom: 0; }
          .sidebar-projectImage img { max-width: 100% !important; max-height: none !important; width: 100%; height: auto; }
          .sidebar-projectVersion { text-align: left; }
          </style>
          """

        _ ->
          ""
      end,
      extras: [
        "../docs/introduction.md": [title: "Introduction"],
        "../docs/metadata-workflow.md": [title: "Metadata: Source → File Workflow"],
        "../docs/metrics.md": [title: "Metrics"]
      ],
      groups_for_extras: [
        Guides: [
          "../docs/metadata-workflow.md",
          "../docs/metrics.md"
        ]
      ],
      groups_for_modules: [
        "Metadata Sources": [~r/Stashix\.Metadata\.Sources/],
        "Metadata Core": [~r/Stashix\.Metadata/],
        Library: [~r/Stashix\.Library/],
        Scanner: [~r/Stashix\.Scanner/],
        API: [~r/StashixWeb\.API/],
        Web: [~r/StashixWeb/]
      ]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Stashix.Application, []},
      extra_applications: [:logger, :runtime_tools, :os_mon]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.8.0"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.10"},
      {:ecto_psql_extras, "~> 0.6"},
      {:postgrex, ">= 0.0.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.0"},
      {:floki, "~> 0.38"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.9.0"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5.1", runtime: Mix.env() == :dev},
      {:lucide, github: "lucide-icons/lucide", tag: "1.96.0", sparse: "icons", app: false, compile: false, depth: 1},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_metrics_prometheus_core, "~> 1.1"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.3.0"},
      {:bandit, "~> 1.5"},
      {:guardian, "~> 2.0"},
      {:bcrypt_elixir, "~> 4.0"},
      {:sweet_xml, "~> 0.7"},
      {:req, "~> 0.7"},
      {:oban, "~> 2.19"},
      {:cloak_ecto, "~> 1.3"},
      {:unzip, "~> 0.13"},
      {:cors_plug, "~> 3.0"},
      {:file_system, "~> 1.0"},
      {:exqlite, "~> 0.44"},
      {:image, "~> 1.0"},
      {:open_api_spex, "~> 3.21"},
      {:scalar_api_plug, "~> 0.3.0"},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["tailwind stashix", "esbuild stashix"],
      "assets.deploy": [
        "tailwind stashix --minify",
        "esbuild stashix --minify",
        "phx.digest"
      ]
    ]
  end
end
