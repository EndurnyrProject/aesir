defmodule Aesir.ZoneServer.Gm.Commands.RaiseMap do
  @moduledoc "Restores players who are still the same corpses when their sessions act."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Operation
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @impl true
  def name, do: "raisemap"
  @impl true
  def execute(_, %{game_state: %{map_name: map}} = ctx) do
    selected =
      for id <- SpatialIndex.get_players_on_map(map),
          {:ok, {_, player, pid}} <- [UnitRegistry.get_unit(:player, id)],
          PlayerState.corpse?(player),
          do: {pid, player.last_death_epoch}

    Operation.start(ctx, name(), fn -> restore(map, selected) end)
  end

  defp restore(map, selected) do
    counts =
      Task.Supervisor.async_stream_nolink(
        Aesir.ZoneServer.TaskSupervisor,
        selected,
        fn {pid, _} = token ->
          GenServer.call(pid, {:raise_on_map, map, token}, 3000)
        end,
        ordered: false,
        max_concurrency: 16,
        on_timeout: :kill_task
      )
      |> Enum.frequencies_by(fn
        {:ok, result} -> result
        {:exit, _} -> :unconfirmed
      end)

    {if(counts[:unconfirmed], do: :error, else: :ok),
     "Raised: #{counts[:raised] || 0}, unconfirmed: #{counts[:unconfirmed] || 0}"}
  end
end
