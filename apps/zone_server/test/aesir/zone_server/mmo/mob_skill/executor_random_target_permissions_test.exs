defmodule Aesir.ZoneServer.Mmo.MobSkill.ExecutorRandomTargetPermissionsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @map "prontera"

  defp mob,
    do: build(:mob_state, instance_id: 5001, hp: 500, mob_data: build(:mob_definition, hp: 500))

  defp random_row,
    do: build(:mob_skill_row, target: :randomtarget, skill: "MG_FIREBOLT", skill_id: 19)

  defp register_player(attrs) do
    id = System.unique_integer([:positive])

    player =
      PlayerStateFixture.build(
        Map.merge(%{character_id: id, map_name: @map, x: 101, y: 100, stats: %{}}, attrs)
      )

    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, @map)
    on_exit(fn -> UnitRegistry.unregister_player(id, self()) end)
    id
  end

  defp in_range(ids),
    do:
      stub(SpatialIndex, :units_in_area, fn @map, _, _, _, _ -> Enum.map(ids, &{:player, &1}) end)

  test "random-target skill row skips a spawn-invincible player" do
    invincible = register_player(%{invincible_timer: make_ref()})
    plain = register_player(%{})

    in_range([invincible])
    assert Executor.resolve_target(mob(), random_row()) == {:error, :no_target}

    in_range([invincible, plain])
    assert Executor.resolve_target(mob(), random_row()) == {:ok, {:unit, :player, plain}}
  end

  test "random-target skill row never picks an immune player" do
    immune = register_player(%{attack_immune: true})
    plain = register_player(%{})

    in_range([immune])
    assert Executor.resolve_target(mob(), random_row()) == {:error, :no_target}

    in_range([immune, plain])
    assert Executor.resolve_target(mob(), random_row()) == {:ok, {:unit, :player, plain}}
  end
end
