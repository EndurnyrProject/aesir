defmodule Aesir.ZoneServer.Mmo.Skill.ItemCastPresenceTest do
  use ExUnit.Case,
    async: true,
    parameterize: [%{keep_requirement?: false}, %{keep_requirement?: true}]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @cold_bolt 14

  setup :setup_ets_tables

  test "item Cold Bolt ends silently when its target warps and becomes invincible", %{
    keep_requirement?: keep?
  } do
    caster = build(:player_state, x: 50, y: 50)
    target = build(:player_state, x: 51, y: 50)
    id = target.character_id
    aim = {:unit, id}
    destination = "geffen"

    :ok = MapFlags.set_runtime(caster.map_name, :pvp, true)
    :ok = MapFlags.set_runtime(destination, :pvp, true)
    :ok = UnitRegistry.register_player(target, self())
    :ok = SpatialIndex.add_player(id, target.x, target.y, target.map_name)

    assert {:casting, casting, _info} =
             Interpreter.begin_item_cast(caster, @cold_bolt, 1, aim, &{:ok, &1}, keep?)

    :ok =
      UnitRegistry.update_unit_state(:player, id, %{
        target
        | map_name: destination,
          invincible_timer: make_ref()
      })

    :ok = SpatialIndex.update_unit_position(:player, id, target.x, target.y, destination)

    assert {:error, :different_map} =
             Interpreter.complete_item_cast(casting, @cold_bolt, 1, aim, keep?)
  end
end
