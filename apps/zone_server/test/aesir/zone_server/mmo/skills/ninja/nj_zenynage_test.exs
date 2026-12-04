defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjZenynageTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Factory
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjZenynage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})
    stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> false end)
    stub(DamageShared, :roll, fn _min, max -> max - 1 end)
    stub(ModifierCalculator, :get_battle_modifiers, fn _type, _id -> %{} end)
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
    stub(StatusInterpreter, :absorb_hit, fn _type, _id, damage, _info -> {damage, :hit} end)
    stub(StatusInterpreter, :after_damage_taken, fn _type, _id, _info -> 0 end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
    stub(Combat, :resolve_target_position, fn _target -> {:ok, :mob, {15, 10, "prontera"}} end)

    stub(MobSession, :apply_damage, fn _pid, damage, _attacker_id, _metadata ->
      send(self(), {:damage, damage})
      :ok
    end)

    stub(PlayerSession, :apply_damage, fn _pid, damage, _attacker, _hit_info ->
      send(self(), {:damage, damage})
      :ok
    end)

    :ok
  end

  test "a lv10 throw at its top roll deals and pays 3333 at a boss and 5000 at a player" do
    mob_target(class: :boss)
    assert {:ok, %{zeny: 6_667}} = throw_zeny(ninja(10_000), 10)
    assert_received {:damage, 3_333}

    player_target()
    assert {:ok, %{zeny: 5_000}} = throw_zeny(ninja(10_000), 10)
    assert_received {:damage, 5_000}
  end

  test "a plant takes and costs 1" do
    mob_target(modes: [:ignore_misc])
    assert {:ok, %{zeny: 9_999}} = throw_zeny(ninja(10_000), 10)
    assert_received {:damage, 1}
  end

  test "a caster holding 1000 zeny deals and pays exactly 1000, the cast end itself pays none" do
    mob_target([])
    caster = ninja(1_000)

    assert {:ok, thrown} = Interpreter.complete_cast(caster, 526, 2, {:unit, 2_000})
    assert_received {:damage, 1_000}
    assert thrown.zeny == 0
  end

  test "a monster caster throws the whole damage and pays nothing" do
    mob_target([])

    caster =
      build(:mob_state, instance_id: 3_000, mob_data: TestMob.definition([]), x: 10, y: 10)
      |> TestMob.publish()

    assert {:ok, ^caster} = NjZenynage.cast(caster, {:unit, 2_000}, 10, NjZenynage.definition())
    assert_received {:damage, 10_000}
  end

  test "an Emperium refused at cast end spends the SP but no zeny and deals nothing" do
    mob_target(id: 1_288)
    caster = put_in(ninja(10_000).stats.current_state.sp, 100)

    assert {:failed, refused, :skill_not_allowed, :type1_only} =
             Interpreter.complete_cast(caster, 526, 10, {:unit, 2_000})

    assert refused.zeny == 10_000
    assert refused.stats.current_state.sp == 50
    refute_received {:damage, _}
  end

  test "siege ground does not cut the throw" do
    :ok = MapFlags.set_runtime("prontera", :gvg_castle, true)
    mob = mob_target([])
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())

    assert {:ok, %{zeny: 9_000}} = throw_zeny(ninja(10_000), 1)
    assert_received {:damage, 1_000}
  end

  test "a retained-requirement item throw above level 10 needs and spends the filled requirement, held at level 13" do
    mob_target([])
    keep = &{:ok, &1}
    ninja = &put_in(ninja(&1).stats.current_state.sp, 100)

    assert {:error, :insufficient_zeny, _caster, :after_start} =
             Interpreter.begin_item_cast(ninja.(5_000), 526, 11, {:unit, 2_000}, keep, true)

    refute_received {:damage, _}

    assert {:instant, thrown} =
             Interpreter.begin_item_cast(ninja.(6_600), 526, 14, {:unit, 2_000}, keep, true)

    assert_received {:damage, 6_600}
    assert thrown.zeny == 0
    assert thrown.stats.current_state.sp == 50
  end

  defp throw_zeny(caster, level),
    do: NjZenynage.cast(caster, {:unit, 2_000}, level, NjZenynage.definition())

  defp ninja(zeny) do
    %{stats: stats} =
      state =
      PlayerState.new(
        Factory.build(:character,
          id: 1_000,
          account_id: 1_000,
          class: 25,
          last_map: "prontera",
          last_x: 10,
          last_y: 10,
          hp: 100,
          sp: 100,
          zeny: zeny
        )
      )

    %{
      state
      | stats: %{stats | progression: %{stats.progression | learned_skills: %{526 => 10}}}
    }
  end

  defp mob_target(opts) do
    mob =
      build(:mob_state,
        instance_id: 2_000,
        mob_id: Keyword.get(opts, :id, 1_002),
        mob_data: TestMob.definition([hp: 100_000] ++ opts),
        x: 15,
        y: 10
      )
      |> TestMob.publish()

    stub(TargetResolver, :resolve, fn _target -> {:ok, self(), mob, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn _state, :mob -> :ok end)
    mob
  end

  defp player_target do
    player =
      PlayerState.new(
        Factory.build(:character,
          id: 2_000,
          account_id: 2_000,
          last_map: "prontera",
          last_x: 15,
          last_y: 10,
          hp: 100_000
        )
      )

    stub(TargetResolver, :resolve, fn _target -> {:ok, self(), player, :player} end)
    stub(TargetResolver, :ensure_targetable, fn _state, :player -> :ok end)
  end
end
