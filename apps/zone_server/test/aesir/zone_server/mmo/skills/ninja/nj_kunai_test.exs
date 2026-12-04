defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKunaiTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjKunai
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @icicle_kunai 13_255

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})
    stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> false end)
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)
    stub(ModifierCalculator, :get_battle_modifiers, fn _type, _id -> %{} end)
    stub(AttackValidator, :validate, fn _attacker, _target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2_000, _attack_info -> :continue end)
    stub(StatusInterpreter, :absorb_hit, fn :mob, 2_000, damage, _info -> {damage, :hit} end)
    stub(StatusInterpreter, :after_damage_taken, fn :mob, 2_000, _info -> 0 end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(EquipComa, :trigger?, fn _attacker, _target -> false end)

    stub(MobSession, :apply_damage, fn _pid, damage, _attacker_id, _metadata ->
      send(self(), {:damage, damage})
      :ok
    end)

    :ok
  end

  describe "renewal" do
    @describetag game_mode: :renewal

    test "a would-be miss at lv5 lands three hits of 500 percent" do
      target({:neutral, 1})

      mob =
        caster_mob(
          atk: 0,
          atk2: 0,
          level: 30,
          stats: %{str: 20, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}
        )

      assert :ok = NjKunai.mob_cast(mob, {:unit, :mob, 2_000}, 5, NjKunai.definition(), %{})
      assert_received {:damage, 750}
    end
  end

  describe "pre-renewal" do
    @describetag game_mode: :pre_renewal

    test "a fled lv5 throw deals three neutral Kunai ATK per hit and spends one Kunai" do
      target({:neutral, 1})
      caster = ninja()

      assert {:ok, thrown} = Interpreter.complete_cast(caster, 524, 5, {:unit, 2_000})
      assert_received {:damage, 270}
      assert thrown.inventory[1].amount == 1

      target({:ghost, 1})
      assert {:ok, ^caster} = NjKunai.cast(caster, {:unit, 2_000}, 5, NjKunai.definition())
      assert_received {:damage, 66}
    end

    test "a mob's Kunai adds no ATK but still takes the whole damage neutral again" do
      stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
      mob = caster_mob(atk: 80, atk2: 80)

      target({:neutral, 1})
      assert :ok = NjKunai.mob_cast(mob, {:unit, :mob, 2_000}, 5, NjKunai.definition(), %{})
      assert_received {:damage, 240}

      target({:ghost, 1})
      assert :ok = NjKunai.mob_cast(mob, {:unit, :mob, 2_000}, 5, NjKunai.definition(), %{})
      assert_received {:damage, 15}
    end
  end

  defp caster_mob(definition) do
    build(:mob_state, instance_id: 3_000, mob_data: TestMob.definition(definition), x: 10, y: 10)
    |> TestMob.publish()
  end

  defp ninja do
    %{stats: stats} =
      state =
      PlayerState.new(
        Aesir.Factory.build(:character,
          id: 1_000,
          account_id: 1_000,
          class: 25,
          last_map: "prontera",
          last_x: 10,
          last_y: 10,
          hp: 100,
          sp: 100
        )
      )

    %{
      state
      | stats: %{
          stats
          | progression: %{stats.progression | learned_skills: %{524 => 5}},
            modifiers: %{
              stats.modifiers
              | equipment: Map.put(stats.modifiers.equipment, :ammo_atk, 30)
            }
        },
        inventory: %{1 => %InventoryItem{nameid: @icicle_kunai, amount: 2, equip: 0x008000}}
    }
  end

  defp target(element) do
    stats = %{str: 10, agi: 10, vit: 0, int: 5, dex: 10, luk: 5}

    mob =
      build(:mob_state,
        instance_id: 2_000,
        mob_data: TestMob.definition(element: element, hp: 10_000, stats: stats),
        x: 15,
        y: 10
      )
      |> TestMob.publish()

    stub(TargetResolver, :resolve, fn _target -> {:ok, self(), mob, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn _state, :mob -> :ok end)
    stub(Combat, :resolve_target_position, fn _target -> {:ok, :mob, {15, 10, "prontera"}} end)
  end
end
