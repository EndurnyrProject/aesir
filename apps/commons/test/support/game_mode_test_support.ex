defmodule Aesir.GameModeTestSupport do
  @moduledoc """
  Configures native ExUnit selection for the booted game mode across umbrella apps, and adds
  the agent-readable report next to the configured formatters: every run replaces
  `tmp/test-report-<app>.txt` at the umbrella root with each failure and a one-line summary.
  """

  alias Aesir.Commons.GameMode

  @doc "Starts ExUnit without discarding exclusions configured by another app or the caller."
  @spec start(keyword()) :: :ok
  def start(opts \\ []) do
    opposite_mode =
      case GameMode.mode() do
        :renewal -> :pre_renewal
        :pre_renewal -> :renewal
      end

    exclusions =
      Enum.uniq(
        Keyword.get(ExUnit.configuration(), :exclude, []) ++
          Keyword.get(opts, :exclude, []) ++
          [game_mode: opposite_mode, integration_re: true, integration_pre_re: true]
      )

    {:ok, _} = Application.ensure_all_started(:ex_machina)

    opts
    |> Keyword.put(:exclude, exclusions)
    |> Keyword.merge(report_formatter())
    |> ExUnit.start()

    Faker.start()
  end

  defp report_formatter do
    formatters = Keyword.get(ExUnit.configuration(), :formatters, [ExUnit.CLIFormatter])

    [
      formatters: Enum.uniq(formatters ++ [Trogon.Test.AIFormatter]),
      trogon_test_ai_formatter: [path: report_path()]
    ]
  end

  # Every app shares the umbrella's deps directory, so its parent is the umbrella root
  # whether the run started there or inside the app.
  defp report_path do
    root = Path.dirname(Mix.Project.deps_path())
    Path.join([root, "tmp", "test-report-#{Mix.Project.config()[:app]}.txt"])
  end
end
