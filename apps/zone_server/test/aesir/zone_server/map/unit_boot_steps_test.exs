defmodule Aesir.ZoneServer.Map.UnitBootStepsTest do
  # Replaces the node-wide NPC registry.
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Npc.Events
  alias Aesir.ZoneServer.Npc.Registry

  defmodule InitNpc do
    @moduledoc false
    defmacro __using__(spawn) do
      quote do
        use Aesir.ZoneServer.Npc, spawn: unquote(spawn)

        @impl true
        def on_talk(ctx), do: ctx

        @impl true
        def on_event("OnInit", ctx) do
          send(:unit_boot_steps_probe, {:initialized, ctx.npc_gid})
          ctx
        end
      end
    end
  end

  defmodule ProNpc do
    use InitNpc, [%{map: "prontera", x: 10, y: 10, sprite: 58, name: "Pro"}]
  end

  defmodule IzNpc do
    use InitNpc, [%{map: "izlude", x: 10, y: 10, sprite: 58, name: "Iz"}]
  end

  defmodule FloatingNpc do
    use InitNpc, [%{name: "Floating", unique_name: "UnitBootFloating"}]
  end

  defmodule BothNpc do
    use InitNpc, [
      %{map: "prontera", x: 20, y: 20, sprite: 58, name: "BothA"},
      %{map: "izlude", x: 20, y: 20, sprite: 58, name: "BothB"}
    ]
  end

  setup :setup_ets_tables

  setup do
    Aesir.TestProbe.register!(:unit_boot_steps_probe)
    on_exit(fn -> :persistent_term.erase(Registry) end)
    Registry.reload([ProNpc, IzNpc, FloatingNpc, BothNpc])
    :ok
  end

  test "run_on_init/1 with maps runs only those maps' handlers" do
    [pro, both_a] = Registry.gids_on("prontera")
    [floating] = Registry.gids_on(nil)

    assert :ok = Events.run_on_init(maps: ["prontera"])

    assert_receive {:initialized, ^pro}
    assert_receive {:initialized, ^both_a}
    refute_receive {:initialized, _other}

    assert :ok = Events.run_on_init(maps: [nil])

    assert_receive {:initialized, ^floating}
    refute_receive {:initialized, _other}
  end

  test "gids_on/1 and modules_only_on/1" do
    assert length(Registry.gids_on("izlude")) == 2
    assert Registry.gids_on("geffen") == []

    assert Registry.modules_only_on("prontera") == [ProNpc]
    assert Registry.modules_only_on("izlude") == [IzNpc]
    assert Registry.modules_only_on(nil) == [FloatingNpc]
  end

  test "init/1 then hydrate/1 restores one castle" do
    [castle, other | _rest] = CastleDb.all()

    assert :ok = CastleStore.init(castle)

    assert :ok =
             CastleStore.hydrate(%{
               castle.id => %{
                 guild_id: 7,
                 economy: 3,
                 defense: 4,
                 invested_economy: 1,
                 invested_defense: 2
               }
             })

    assert CastleStore.owner(castle.id) == 7
    assert %{economy: 3, defense: 4} = CastleStore.economy(castle.id)
    assert CastleStore.owner(other.id) == nil
  end
end
