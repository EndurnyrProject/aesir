defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectMerchantLineTest do
  @moduledoc """
  The Merchant line's no-damage effects: a coating reports its start result and
  shows nothing on a target missing the piece, Maximize Power reports ending
  when it runs, a monster's Cart Boost shows one effect, and the menu skills
  Weapon Repair and Identify show nothing.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmCpArmor
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsMaximize
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsRepairweapon
  alias Aesir.ZoneServer.Mmo.Skills.Merchant.McIdentify
  alias Aesir.ZoneServer.Mmo.Skills.Whitesmith.WsCartboost
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @adventurer_suit 2301

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn map, x, y, range, packet ->
      if match?(%SkillEffect{}, packet), do: send(test_pid, {:effect, {map, x, y, range}, packet})
      :ok
    end)

    :ok
  end

  test "Chemical Protection shows its start result" do
    caster = register(player(100, 100))
    armored = register(player(102, 100, @adventurer_suit))
    dead = register(%{player(104, 100, @adventurer_suit) | action_state: :dead})
    bare = register(player(106, 100, nil))
    definition = AmCpArmor.definition()

    assert {:ok, ^caster} = AmCpArmor.cast(caster, {:unit, armored.character_id}, 3, definition)

    assert_receive {:effect, {"prontera", 102, 100, _range},
                    %SkillEffect{skill_id: 236, level: 3, result: 1} = started}

    assert {started.src_id, started.target_id} == {caster.character_id, armored.character_id}

    assert {:ok, ^caster} = AmCpArmor.cast(caster, {:unit, dead.character_id}, 3, definition)
    assert_receive {:effect, _origin, %SkillEffect{skill_id: 236, result: 0} = refused}
    assert refused.target_id == dead.character_id

    assert {:failed, ^caster, :invalid_target, :spare_items} =
             AmCpArmor.cast(caster, {:unit, bare.character_id}, 3, definition)

    refute_received {:effect, _origin, _packet}
  end

  test "Maximize Power shows the result of ending when it is running" do
    caster = register(player(100, 100))
    id = caster.character_id
    :ok = StatusStorage.apply_status(:player, id, :sc_maximizepower)

    assert {:ok, ^caster} = BsMaximize.cast(caster, :self, 2, BsMaximize.definition())

    refute StatusStorage.has_status?(:player, id, :sc_maximizepower)

    assert_receive {:effect, _origin,
                    %SkillEffect{skill_id: 114, src_id: ^id, target_id: ^id, level: 2, result: 1}}
  end

  test "a monster casting Cart Boost shows one effect" do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, instance_id: id, x: 10, y: 10)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())

    assert :ok = WsCartboost.mob_cast(mob, {:unit, :mob, id}, 1, WsCartboost.definition(), %{})

    assert_receive {:effect, {"prontera", 10, 10, _range},
                    %SkillEffect{skill_id: 387, src_id: ^id, target_id: ^id, result: 1}}

    refute_received {:effect, _origin, _packet}
  end

  test "Weapon Repair and Identify show nothing" do
    inventory = %{
      0 => %InventoryItem{nameid: 1101, amount: 1, identify: 0},
      1 => %InventoryItem{nameid: 1101, amount: 1, identify: 1, attribute: 1}
    }

    caster = register(%{player(100, 100) | inventory: inventory})

    assert {:ok, %{pending_menu_offer: %{skill_id: 40, entry_ids: [0]}}} =
             McIdentify.cast(caster, :self, 1, McIdentify.definition())

    assert {:ok, %{pending_menu_offer: %{skill_id: 108, entry_ids: [1]}}} =
             BsRepairweapon.cast(caster, :self, 1, BsRepairweapon.definition())

    refute_received {:effect, _origin, _packet}
  end

  defp player(x, y, armor \\ nil) do
    build(:player_state,
      character_id: System.unique_integer([:positive]),
      x: x,
      y: y,
      stats: %{
        combat_stats: %CombatStats{},
        progression: %{job_id: 18, base_level: 99, job_level: 50},
        equipment: %{armor: armor}
      }
    )
  end

  defp register(%PlayerState{} = player) do
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
