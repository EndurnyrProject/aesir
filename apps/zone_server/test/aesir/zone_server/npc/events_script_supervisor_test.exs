defmodule Aesir.ZoneServer.Npc.EventsScriptSupervisorTest do
  # Replaces the node-wide NPC registry.
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Npc.Events
  alias Aesir.ZoneServer.Npc.InteractionSupervisor
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @map "script_supervisor_map"

  defmodule Waiter do
    @moduledoc false
    @spec wait(atom(), Aesir.ZoneServer.Script.Ctx.t()) :: Aesir.ZoneServer.Script.Ctx.t()
    def wait(tag, ctx) do
      send(:script_supervisor_probe, {tag, self()})

      receive do
        :finish -> ctx
      end
    end
  end

  defmodule MapNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{map: "script_supervisor_map", x: 1, y: 1, sprite: 58, name: "ScriptsProbe"}
      ]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnProbe", ctx), do: Waiter.wait(:running, ctx)
    def on_event("OnTouch", ctx), do: Waiter.wait(:attached, ctx)

    def on_event("OnInit", ctx) do
      send(:script_supervisor_probe, {:init, self()})
      sleep(ctx, 60_000)
    end
  end

  defmodule FloatingNpc do
    use Aesir.ZoneServer.Npc, spawn: [%{name: "FloatingProbe", unique_name: "FloatingProbe"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnProbe", ctx), do: Waiter.wait(:running, ctx)
  end

  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 4, 4)})
    Aesir.TestProbe.register!(:script_supervisor_probe)
    on_exit(fn -> :persistent_term.erase(Registry) end)
    Registry.reload([MapNpc, FloatingNpc])
    :ok
  end

  # The supervisor of `map`'s detached scripts: the running one, or one started here.
  defp scripts_supervisor(map) do
    case Elixir.Registry.lookup(Aesir.ZoneServer.MapRegistry, {:scripts, map}) do
      [{pid, _value}] ->
        pid

      [] ->
        name = {:via, Elixir.Registry, {Aesir.ZoneServer.MapRegistry, {:scripts, map}}}
        start_supervised!({Task.Supervisor, name: name}, id: {:scripts, map})
    end
  end

  test "a detached event runs under its map's script supervisor" do
    supervisor = scripts_supervisor(@map)

    assert :ok = Events.trigger("ScriptsProbe::OnProbe")

    assert_receive {:running, pid}
    assert pid in Task.Supervisor.children(supervisor)
    send(pid, :finish)
  end

  test "a floating NPC's detached event runs under the world's script supervisor" do
    supervisor = scripts_supervisor(Placement.world())

    assert :ok = Events.trigger("FloatingProbe::OnProbe")

    assert_receive {:running, pid}
    assert pid in Task.Supervisor.children(supervisor)
    send(pid, :finish)
  end

  test "stopping the map's script supervisor stops a sleeping OnInit loop" do
    _supervisor = scripts_supervisor(@map)

    assert :ok = Events.run_on_init(maps: [@map])

    assert_receive {:init, pid}
    ref = Process.monitor(pid)
    :ok = stop_supervised!({:scripts, @map})

    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
  end

  test "without a script supervisor the global one is used" do
    assert :ok = Events.trigger("ScriptsProbe::OnProbe")

    assert_receive {:running, pid}
    assert pid in Task.Supervisor.children(InteractionSupervisor)
    send(pid, :finish)
  end

  test "a player-attached event stays on the global supervisor" do
    supervisor = scripts_supervisor(@map)
    [gid] = Registry.gids_on(@map)

    ctx = %Ctx{
      char_id: 1,
      account_id: 100,
      connection_pid: self(),
      game_state: %PlayerState{character_id: 1, account_id: 100},
      source: {:npc, :test_npc},
      npc_gid: gid
    }

    assert {:ok, pid} = Events.trigger_attached(gid, "OnTouch", ctx, self())

    assert_receive {:attached, ^pid}
    refute pid in Task.Supervisor.children(supervisor)
    assert pid in Task.Supervisor.children(InteractionSupervisor)
    send(pid, :finish)
  end
end
