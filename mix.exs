defmodule Aesir.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.20.0",
      start_permanent: Mix.env() == :prod,
      dialyzer: dialyzer(),
      deps: deps(),
      aliases: aliases()
    ]
  end

  def cli do
    [
      preferred_envs: [
        "test.integration": :test,
        "test.re": :test,
        "test.pre_re": :test,
        "test.integration.re": :test,
        "test.integration.pre_re": :test,
        "test.tia.re": :test,
        "test.tia.pre_re": :test,
        "test.tia.integration.re": :test,
        "test.tia.integration.pre_re": :test
      ]
    ]
  end

  defp aliases do
    [
      sobelow: ["cmd mix sobelow --no-router --private --skip --exit Low"],
      "test.integration": &test_integration/1,
      "test.re": &test_mode("renewal", "test", &1),
      "test.pre_re": &test_mode("pre_renewal", "test", &1),
      "test.integration.re": &test_mode("renewal", "test.integration", &1),
      "test.integration.pre_re": &test_mode("pre_renewal", "test.integration", &1),
      "test.tia.re": &test_tia(:renewal, :unit, &1),
      "test.tia.pre_re": &test_tia(:pre_renewal, :unit, &1),
      "test.tia.integration.re": &test_tia(:renewal, :integration, &1),
      "test.tia.integration.pre_re": &test_tia(:pre_renewal, :integration, &1)
    ]
  end

  defp test_mode(mode, task, args) do
    System.put_env("AESIR_DB_MODE", mode)
    Mix.Task.run(task, args)
  end

  defp test_integration(args) do
    Mix.Task.run("app.config")

    mode = Application.get_env(:commons, :game_mode, :renewal)
    Mix.Task.run("test", ["--only", "#{integration_tag(mode)}:true" | args])
  end

  defp integration_tag(:renewal), do: :integration_re
  defp integration_tag(:pre_renewal), do: :integration_pre_re

  defp test_tia(mode, suite, args) do
    # Selective --update records files directly without forwarding mix test's --only.
    if suite == :integration do
      ExUnit.start(autorun: false, exclude: [:test], include: [{integration_tag(mode), true}])
    end

    manifest = ".laser_beam_tia/#{mode}-#{suite}.json"
    test_mode(Atom.to_string(mode), "test.tia", ["--base", "HEAD", "--manifest", manifest | args])
  end

  defp dialyzer do
    [
      plt_add_apps: [:mix],
      # zone_server is a leaf app, so no other app needs its contracts in the PLT.
      # They serialize to hundreds of MB, and term_to_binary/2 silently truncates a
      # compressed term above 4 GiB, which once left an unreadable PLT.
      plt_ignore_apps: [:zone_server],
      ignore_warnings: ".dialyzer_ignore.exs"
    ]
  end

  defp deps do
    [
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:hush, "~> 1.2"},
      {:laser_beam_tia, "~> 0.3.11", only: [:dev, :test], runtime: false},
      {:oeditus_credo, "~> 0.8", only: [:dev], runtime: false}
    ]
  end
end
