defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjSyurikenTest do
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
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjSyuriken
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @shuriken 13_250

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

    test "Shuriken Training adds 3 mastery ATK per level, scaled by the 150% ratio" do
      target({:neutral, 1})
      trained = ninja(%{522 => 10, 523 => 10})

      assert {:ok, ^trained} =
               NjSyuriken.cast(trained, {:unit, 2_000}, 10, NjSyuriken.definition())

      assert_received {:damage, trained_damage}

      untrained = ninja(%{523 => 10})
      assert {:ok, _} = NjSyuriken.cast(untrained, {:unit, 2_000}, 10, NjSyuriken.definition())
      assert_received {:damage, untrained_damage}

      assert trained_damage - untrained_damage == 45
    end

    test "a copied throw without Shuriken Training casts with no mastery ATK and spends a Shuriken" do
      target({:neutral, 1})
      NjSyuriken.cast(ninja(%{523 => 10}), {:unit, 2_000}, 10, NjSyuriken.definition())
      assert_received {:damage, untrained_damage}

      assert {:ok, thrown} = Interpreter.cast(rogue(), 523, 10, {:unit, 2_000})
      assert_received {:damage, ^untrained_damage}
      assert thrown.inventory[1].amount == 1
    end
  end

  describe "pre-renewal" do
    @describetag game_mode: :pre_renewal

    test "a fled lv10 throw deals 4*10 + 3*10 + 10 ATK neutral and spends one Shuriken" do
      target({:neutral, 1})
      caster = ninja(%{522 => 10, 523 => 10})

      assert {:ok, thrown} = Interpreter.complete_cast(caster, 523, 10, {:unit, 2_000})
      assert_received {:damage, 80}
      assert thrown.inventory[1].amount == 1
      assert thrown.stats.current_state.sp == caster.stats.current_state.sp - 2

      target({:ghost, 1})
      assert {:ok, ^caster} = NjSyuriken.cast(caster, {:unit, 2_000}, 10, NjSyuriken.definition())
      assert_received {:damage, 20}
    end

    test "a copied fled throw adds no Shuriken Training ATK and spends a Shuriken" do
      target({:neutral, 1})

      assert {:ok, thrown} = Interpreter.cast(rogue(), 523, 10, {:unit, 2_000})
      assert_received {:damage, 50}
      assert thrown.inventory[1].amount == 1
    end

    test "a mob caster adds only 4 ATK per level, without Shuriken Training or ammo" do
      target({:neutral, 1})
      mob = build(:mob_state, instance_id: 3_000, x: 10, y: 10) |> TestMob.publish()

      assert :ok =
               NjSyuriken.mob_cast(mob, {:unit, :mob, 2_000}, 10, NjSyuriken.definition(), %{})

      assert_received {:damage, 40}
    end
  end

  defp ninja(skills), do: player(25, skills)

  defp rogue do
    %{stats: stats} = rogue = player(17, %{})
    %{rogue | stats: %{stats | granted_skills: %{523 => 10}}}
  end

  defp player(job, skills) do
    %{stats: stats} =
      state =
      PlayerState.new(
        Aesir.Factory.build(:character,
          id: 1_000,
          account_id: 1_000,
          class: job,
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
          | progression: %{stats.progression | learned_skills: skills},
            modifiers: %{
              stats.modifiers
              | equipment: Map.put(stats.modifiers.equipment, :ammo_atk, 10)
            }
        },
        inventory: %{1 => %InventoryItem{nameid: @shuriken, amount: 2, equip: 0x008000}}
    }
  end

  defp target(element) do
    mob =
      build(:mob_state,
        instance_id: 2_000,
        mob_data: TestMob.definition(element: element, hp: 10_000),
        x: 15,
        y: 10
      )
      |> TestMob.publish()

    stub(TargetResolver, :resolve, fn _target -> {:ok, self(), mob, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn _state, :mob -> :ok end)
    stub(Combat, :resolve_target_position, fn _target -> {:ok, :mob, {15, 10, "prontera"}} end)
  end
end
