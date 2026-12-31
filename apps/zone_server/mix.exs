defmodule ZoneServer.MixProject do
  use Mix.Project

  def project do
    [
      app: :zone_server,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      dialyzer: dialyzer()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {Aesir.ZoneServer.Application, []}
    ]
  end

  defp deps do
    [
      {:commons, in_umbrella: true},
      {:local_cluster, "~> 2.0", only: [:test], runtime: false},
      {:peri, "~> 0.12.3"},
      {:yaml_elixir, "~> 2.11"},
      {:ymlr, "~> 5.0", only: [:dev, :test]}
    ]
  end

  defp aliases do
    [
      tidewave:
        "run --no-halt -e 'Agent.start(fn -> Bandit.start_link(plug: Tidewave, port: 13000) end)'"
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp dialyzer do
    [
      plt_add_apps: [:mix],
      ignore_warnings: "../../.dialyzer_ignore.exs"
    ]
  end
end
