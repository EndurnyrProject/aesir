defmodule Aesir.ZoneServer.Mmo.Combat.TrapSplitCountTest do
  use ExUnit.Case, async: false
  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.MiscDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = MapFlags.reload()
    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    :ok
  end

  test "trap split counts dead foes but not trap-immune, invincible or GM-invisible ones" do
    caster = build(:player_state, character_id: 1000, map_name: "prontera", x: 150, y: 150)
    enemy = build(:player_state, character_id: 1001, map_name: "prontera", x: 151, y: 150)
    second = build(:player_state, character_id: 1002, map_name: "prontera", x: 152, y: 150)
    test_pid = self()

    stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 2 ->
      [{:player, 1000}, {:player, 1001}, {:player, 1002}]
    end)

    stub(UnitRegistry, :get_player_pid, fn _id -> {:ok, self()} end)

    stub(MiscDamageCalculator, :calculate_misc_damage, fn _attacker, target, opts ->
      send(test_pid, {:base_damage, target.unit_id, opts[:base_damage]})
      {:ok, %{damage: opts[:base_damage]}}
    end)

    stub(PlayerSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)

    for {second, protected?, expected} <- [
          {second, false, 50},
          {%{second | action_state: :dead}, false, 50},
          {second, true, 100},
          {%{second | invincible_timer: make_ref()}, false, 100},
          {%{second | option: Option.id(:invisible)}, false, 100}
        ] do
      stub(UnitRegistry, :get_unit, fn
        :player, 1000 -> {:ok, {PlayerState, caster, self()}}
        :player, 1001 -> {:ok, {PlayerState, enemy, self()}}
        :player, 1002 -> {:ok, {PlayerState, second, self()}}
      end)

      stub(StatusStorage, :get_status, fn
        :player, 1002, :sc_sightblaster when protected? -> %{state: %{trap_immunity: true}}
        _, _, _ -> nil
      end)

      for {id, name} <- [{122, :ht_blastmine}, {123, :ht_claymoretrap}] do
        group = %Group{
          group_id: 1,
          skill_id: id,
          skill_name: name,
          level: 1,
          caster_type: :player,
          caster_id: 1000,
          map_name: "prontera",
          field_all_targets: true
        }

        assert :ok =
                 SkillAttack.execute_field_misc_splash(caster, {150, 150}, 2, group,
                   skill_id: id,
                   skill_level: 1,
                   base_damage: 100,
                   split: true
                 )

        assert_received {:base_damage, 1001, ^expected}
      end
    end
  end
end
