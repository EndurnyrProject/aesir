defmodule Mix.Tasks.Aesir.Import.StatusDurations do
  @shortdoc "Imports each status's duration lookup skill table for the selected mode"
  @moduledoc """
  Imports the `DurationLookup` skill of every status in rAthena's `db/status.yml`,
  with that skill's `Duration1` per-level table from `db/skill_db.yml`, into
  `apps/zone_server/priv/db/<mode>/status_durations.yml`.

      mix aesir.import.status_durations [<rathena_root>] [--mode re|pre-re]

  A script starting a status with no duration reads the table at its first value
  (`StatusEffect.DurationLookup`). Each row carries the status identity (and the
  identities Aesir splits or renames it into), the lookup skill name and its
  durations: one value for every level, or the declared levels in order with 0
  for a level left out. A skill with no `Duration1` has an empty table; a lookup
  naming a skill the mode does not have is dropped, as the reference drops it.
  A later row of the same status or skill replaces only the fields it declares.
  """
  use Mix.Task

  @requirements ["compile"]

  alias Aesir.ZoneServer.Mmo.StatusEffect.CalcFlags
  alias Mix.Tasks.Aesir.Import

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(args) do
    {root, mode} = Import.parse!(args)
    statuses = root |> Path.join("db/status.yml") |> Import.read_mode_filtered!(mode)
    skills = root |> Path.join("db/skill_db.yml") |> Import.read_mode_filtered!(mode)
    rows = convert(statuses, skills)

    output = Import.path("status_durations.yml", mode)
    File.mkdir_p!(Path.dirname(output))
    File.write!(output, Ymlr.document!(rows))
    Mix.shell().info("status durations: #{length(rows)} -> #{output}")
  end

  @doc "Converts status and skill source rows into sorted status duration rows."
  @spec convert([map()], [map()]) :: [map()]
  def convert(status_rows, skill_rows) do
    durations = last_declared(skill_rows, &String.upcase(Map.fetch!(&1, "Name")), "Duration1")

    status_rows
    |> last_declared(&Map.fetch!(&1, "Status"), "DurationLookup")
    |> Enum.flat_map(&status_rows(&1, durations))
    |> Enum.sort_by(& &1["id"])
  end

  defp status_rows({_status, nil}, _durations), do: []

  defp status_rows({status, skill}, durations) do
    case Map.fetch(durations, String.upcase(skill)) do
      {:ok, table} ->
        for id <- CalcFlags.ids_for_source(status),
            do: %{"id" => id, "skill" => skill, "durations" => levels(table)}

      :error ->
        []
    end
  end

  # The last declared `field` of each keyed row; a row without it keeps an
  # earlier value, or nil.
  defp last_declared(rows, key_fn, field) do
    Enum.reduce(rows, %{}, fn row, acc ->
      case Map.fetch(row, field) do
        {:ok, value} -> Map.put(acc, key_fn.(row), value)
        :error -> Map.put_new(acc, key_fn.(row), nil)
      end
    end)
  end

  defp levels(nil), do: []
  defp levels(value) when is_integer(value), do: [value]

  defp levels(entries) when is_list(entries) do
    by_level = Map.new(entries, &{Map.fetch!(&1, "Level"), Map.fetch!(&1, "Time")})
    max_level = by_level |> Map.keys() |> Enum.max()
    for level <- 1..max_level, do: Map.get(by_level, level, 0)
  end
end
