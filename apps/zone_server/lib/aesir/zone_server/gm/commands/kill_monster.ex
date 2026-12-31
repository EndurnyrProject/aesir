defmodule Aesir.ZoneServer.Gm.Commands.KillMonster do
  @moduledoc "Clears with rewards. Only an omitted or unknown map falls back to the issuer's map."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Operation
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor

  @impl true
  def name, do: "killmonster"
  @impl true
  def execute(args, ctx), do: start(args, ctx, name(), :normal_rewards)

  @doc false
  @spec start([String.t()], Command.ctx(), String.t(), CombatHandler.reward_policy()) ::
          :ok | {:error, String.t()}
  def start(args, ctx, command, policy) do
    map = resolve(args, ctx.game_state.map_name)

    Operation.start(ctx, command, fn ->
      case Owner.call(map, __MODULE__, :clear, [map, policy], kind: :write, timeout: 15_000) do
        {:ok, counts} -> summary(map, counts)
        {:error, :map_unavailable} -> {:error, "#{map} unavailable."}
        {:error, :unconfirmed} -> {:error, "#{map} clear unconfirmed."}
      end
    end)
  end

  defp resolve([], current), do: current

  defp resolve([token | _], current) do
    map = binary_part(token, 0, min(15, byte_size(token))) |> String.replace_suffix(".gat", "")
    if MapCache.exists?(map), do: map, else: current
  end

  @doc false
  @spec clear(String.t(), CombatHandler.reward_policy()) :: map()
  def clear(map, policy) do
    Task.Supervisor.async_stream_nolink(
      Aesir.ZoneServer.TaskSupervisor,
      MobSupervisor.get_mob_processes(map),
      &MobSession.clear_on_map(&1, map, policy),
      ordered: false,
      max_concurrency: 16,
      on_timeout: :kill_task
    )
    |> Enum.frequencies_by(fn
      {:ok, result} -> result
      {:exit, _} -> :unconfirmed
    end)
  end

  defp summary(map, counts) do
    text =
      Enum.map_join([:killed, :protected, :reborn, :skipped, :unconfirmed], ", ", fn key ->
        "#{key}: #{Map.get(counts, key, 0)}"
      end)

    {if(Map.has_key?(counts, :unconfirmed), do: :error, else: :ok), "#{map}: #{text}"}
  end
end
