defmodule Aesir.ZoneServer.Mmo.StatusEffect.DurationLookup do
  @moduledoc """
  The duration lookup skill of each status (`status_durations.yml`), read when a
  script starts a status with no duration.

  Such a start (a 0 duration with a positive first value) lasts the lookup
  skill's `Duration1` at that value taken as a skill level, read the way the
  skill database fills and projects its tables (`Skill.Definition.level_value/2`).
  A status with no lookup skill keeps the 0. Loaded at boot; `reload/0` re-reads
  the active mode's data.
  """

  alias Aesir.ZoneServer.Mmo.DataLoader
  alias Aesir.ZoneServer.Mmo.Skill.Definition, as: SkillDefinition

  @doc "Reloads the lookup tables from the active mode's data."
  @spec reload() :: :ok
  def reload do
    :persistent_term.put(__MODULE__, load())
    :ok
  end

  @doc """
  The duration a script start of `status` with `duration` and first value
  `val1` runs with: the lookup skill's duration at level `val1` for a 0
  duration and a positive `val1` (`:infinite` for the skill database's
  infinite -1), `duration` otherwise.
  """
  @spec script_duration(atom(), integer(), integer()) :: integer() | :infinite
  def script_duration(status, 0, val1) when val1 > 0 do
    case Map.get(index(), status, []) do
      [] -> 0
      durations -> durations |> SkillDefinition.level_value(val1) |> infinite()
    end
  end

  def script_duration(_status, duration, _val1), do: duration

  defp infinite(-1), do: :infinite
  defp infinite(duration), do: duration

  defp index do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        loaded = load()
        :persistent_term.put(__MODULE__, loaded)
        loaded

      loaded ->
        loaded
    end
  end

  defp load do
    DataLoader.load("status_durations.yml", "status_durations_v1.etf", fn sources ->
      sources
      |> Enum.flat_map(&DataLoader.parse_file/1)
      |> DataLoader.merge_by_key(& &1["id"])
      |> Map.new(&{String.to_atom(&1["id"]), &1["durations"]})
    end)
  end
end
