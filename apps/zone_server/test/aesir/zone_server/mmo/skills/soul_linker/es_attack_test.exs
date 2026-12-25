defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.EsAttackTest do
  @moduledoc """
  Estin, Estun and Esma: damage, element, side effects, the Esma Ready window
  and what a reflected spell does.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlStin
  alias Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlStun
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @estin 467
  @estun 468
  @esma 469

  @map "es_attack_field"
  @caster 7_901
  @other 7_902
  @mob 7_950

  # An id 3 endow: Weapon Enchant with the fire element.
  @fire 3

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    true = :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 60, 60)})

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), packet)
      :ok
    end)

    :ok
  end

  describe "Estin" do
    test "strikes small targets at 100% plus 10% per level and any other at 1%" do
      caster = player()

      for {size, damage} <- [small: 1_700, medium: 10, large: 10] do
        mob(size: size)
        assert hit(caster, @estin, 7).damage == damage
      end
    end

    test "pushes its target two cells away from the caster, whatever its size" do
      caster = player()

      for size <- [:small, :medium] do
        mob(size: size)
        hit(caster, @estin, 1)
        # The caster stands at 20, 20 and the monster at 24, 20.
        assert_received {:"$gen_cast", {:movement, {:knockback, 24, 20, @map, 26, 20}}}
      end
    end

    test "does not push a monster that no push moves" do
      mob(size: :small, modes: [:knockback_immune])
      hit(player(), @estin, 1)
      refute_received {:"$gen_cast", {:movement, {:knockback, _, _, _, _, _}}}
    end
  end

  describe "Estun" do
    test "strikes any size at 100% plus 5% per level without a push" do
      caster = player()

      for size <- [:small, :medium, :large] do
        mob(size: size)
        assert hit(caster, @estun, 7).damage == 1_350
      end

      refute_received {:"$gen_cast", {:movement, {:knockback, _, _, _, _, _}}}
    end

    test "stuns medium targets alone, at 30% plus 10% per level" do
      test_pid = self()

      stub(Resistance, :roll_rate, fn rate ->
        send(test_pid, {:rate, rate})
        true
      end)

      caster = player()

      for size <- [:small, :large] do
        mob(size: size, level: 90)
        hit(caster, @estun, 7)
        refute StatusStorage.has_status?(:mob, @mob, :sc_stun)
      end

      mob(size: :medium, level: 90)
      hit(caster, @estun, 1)
      # No VIT, no LUK and the caster's level leave the whole 40%.
      assert_received {:rate, 4_000}
      :ok = StatusStorage.remove_status(:mob, @mob, :sc_stun)

      hit(caster, @estun, 7)
      refute_received {:rate, _a_sure_stun_rolls_nothing}

      assert %{val1: 7, started_at: start, expires_at: expiry} =
               StatusStorage.get_status(:mob, @mob, :sc_stun)

      # Classic keeps its 2000 ms; renewal's 1500 ms gain 500 from its duration defense.
      assert expiry - start == 2_000
      assert SlStun.definition(:renewal).duration == List.duplicate(1_500, 7)
    end
  end

  describe "Esma" do
    test "strikes level times at 40% plus the caster's base level" do
      caster = player()
      ready(caster)
      mob([])

      # 130% of 1000 MATK, ten times.
      assert %{damage: 13_000, div: 10, type: type} = hit(caster, @esma, 10)
      assert type == 8
    end

    test "without Esma Ready is refused silently, before its SP is looked at" do
      caster = put_in(player().stats.current_state.sp, 0)
      mob([])

      assert {:error, {:not_ok, :silent}} =
               Interpreter.begin_cast(caster, @esma, 10, {:unit, @mob})

      ready(caster)
      assert {:error, :insufficient_sp} = Interpreter.begin_cast(caster, @esma, 10, {:unit, @mob})
    end

    test "completes on a window that closed during its cast" do
      caster = player()
      mob([])

      assert {:ok, paid} = Interpreter.complete_cast(caster, @esma, 1, {:unit, @mob})
      assert paid.stats.current_state.sp == 492
    end

    test "ends Esma Ready on a monster and on a refused target, for its SP" do
      :ok = MapFlags.set_runtime(@map, :pvp, true)
      mob([])
      other(%{})

      caster = player()
      ready(caster)
      hit(caster, @esma, 1)
      refute ready?(caster)

      ready(caster)

      assert {:failed, paid, :skill_failed} =
               Interpreter.cast(caster, @esma, 1, {:unit, {:player, @other}})

      assert paid.stats.current_state.sp == 492
      refute ready?(caster)
      assert StatusStorage.has_status?(:player, @caster, :sc_stun)
    end
  end

  describe "the element" do
    test "is the endow's, and neutral whatever the weapon, arrow or cards say" do
      # Fire on Earth 1 is 150% and neutral on it 100% in both modes.
      mob(element: {:earth, 1}, size: :small)
      fire_gear = %{atk_ele: :fire, arrow_ele: :fire}
      caster = player(equipment: fire_gear)
      assert PlayerState.to_combatant(caster).weapon.element == :fire

      for {skill, level, neutral, fire} <- [
            {@estin, 5, 1_500, 2_250},
            {@estun, 6, 1_300, 1_950},
            {@esma, 1, 1_300, 1_950}
          ] do
        ready(caster)
        assert hit(caster, skill, level).damage == neutral

        :ok = StatusStorage.apply_status(:player, @caster, :sc_enchantarms, val1: @fire)
        ready(caster)
        assert hit(caster, skill, level).damage == fire
        :ok = StatusStorage.remove_status(:player, @caster, :sc_enchantarms)
      end
    end
  end

  describe "Esma Ready" do
    test "opens for three seconds on Estin and Estun at level 7, never below" do
      caster = player()
      mob([])

      for skill <- [@estin, @estun] do
        hit(caster, skill, 6)
        refute ready?(caster)

        hit(caster, skill, 7)

        assert %{val1: 7, started_at: start, expires_at: expiry} =
                 StatusStorage.get_status(:player, @caster, :sc_sma)

        assert expiry - start == 3_000
        :ok = StatusStorage.remove_status(:player, @caster, :sc_sma)
      end
    end

    test "held already is not renewed" do
      caster = player()
      mob([])
      ready(caster)
      hit(caster, @estin, 7)
      assert %{val1: 1} = StatusStorage.get_status(:player, @caster, :sc_sma)
    end

    @tag game_mode: :pre_renewal
    test "does not open on a strike the caster's own Gravitation Field suppresses" do
      caster = player()
      mob([])
      :ok = StatusStorage.apply_status(:player, @caster, :sc_gravitation, state: %{self?: true})

      assert {:ok, _paid} = Interpreter.cast(caster, @estin, 7, {:unit, @mob})
      refute_received %SkillDamage{}
      refute ready?(caster)
    end

    test "does not open on a refused target" do
      :ok = MapFlags.set_runtime(@map, :pvp, true)
      other(%{})
      caster = player()

      assert {:failed, _paid, :skill_failed} =
               Interpreter.cast(caster, @estin, 7, {:unit, {:player, @other}})

      refute ready?(caster)
    end
  end

  describe "a target immune to magic" do
    setup do
      :ok = MapFlags.set_runtime(@map, :pvp, true)
      other(%{no_magic_damage: 100})
      :ok
    end

    test "shows a miss before the monster rule, and leaves Esma Ready alone" do
      caster = player()

      assert %{damage: 0, missed: true} = hit(caster, @estin, 7)
      refute ready?(caster)

      ready(caster)
      assert %{damage: 0, missed: true} = hit(caster, @esma, 1)
      assert ready?(caster)
      refute StatusStorage.has_status?(:player, @caster, :sc_stun)
    end

    test "loses the status the spell is tied to" do
      :ok = StatusStorage.apply_status(:player, @other, :sc_stun, val1: 1)
      :ok = StatusStorage.apply_status(:player, @other, :sc_sma, val1: 1)
      caster = player()

      hit(caster, @estin, 1)
      assert StatusStorage.has_status?(:player, @other, :sc_stun)

      hit(caster, @estun, 1)
      refute StatusStorage.has_status?(:player, @other, :sc_stun)
      assert StatusStorage.has_status?(:player, @other, :sc_sma)

      ready(caster)
      hit(caster, @esma, 1)
      refute StatusStorage.has_status?(:player, @other, :sc_sma)
    end
  end

  describe "a reflected spell" do
    setup do
      stub(Resistance, :roll_rate, fn _rate -> true end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      other(%{magic_damage_return: 100})
      %{caster: mob(element: {:earth, 1})}
    end

    test "takes the reflector's endow, not its caster's, on the way back", %{caster: caster} do
      :ok = StatusStorage.apply_status(:mob, @mob, :sc_waterweapon, val1: 1)
      # Neutral on Earth 1.
      assert %{src_id: @other, target_id: @mob, damage: 100} = returned(SlStin, caster, 1)

      :ok = StatusStorage.apply_status(:player, @other, :sc_enchantarms, val1: @fire)
      assert %{src_id: @other, target_id: @mob, damage: 150} = returned(SlStin, caster, 1)
    end

    test "stuns its medium caster and opens Esma Ready for the reflector", %{caster: caster} do
      returned(SlStun, caster, 7)

      assert %{source_id: @other, source_type: :player} =
               StatusStorage.get_status(:mob, @mob, :sc_stun)

      assert StatusStorage.has_status?(:player, @other, :sc_sma)
      refute StatusStorage.has_status?(:mob, @mob, :sc_sma)
      refute StatusStorage.has_status?(:player, @other, :sc_stun)
    end

    test "pushes nobody", %{caster: caster} do
      returned(SlStin, caster, 7)
      refute_received {:"$gen_cast", {:movement, {:knockback, _, _, _, _, _}}}
    end
  end

  defp returned(module, caster, level) do
    assert {:ok, ^caster} =
             module.cast(caster, {:unit, {:player, @other}}, level, module.definition())

    assert_received %SkillDamage{} = packet
    packet
  end

  defp hit(caster, skill, level) do
    {:ok, _settled} = Interpreter.cast(caster, skill, level, {:unit, target()})
    assert_received %SkillDamage{skill_id: ^skill, level: ^level, src_id: @caster} = packet
    packet
  end

  defp target do
    if UnitRegistry.unit_exists?(:mob, @mob), do: @mob, else: {:player, @other}
  end

  defp ready(_caster), do: :ok = StatusStorage.apply_status(:player, @caster, :sc_sma, val1: 1)
  defp ready?(_caster), do: StatusStorage.has_status?(:player, @caster, :sc_sma)

  # No MDEF and, at level 1 without INT or VIT, no soft MDEF in either mode.
  defp mob(opts) do
    data =
      TestMob.definition(
        [hp: 1_000_000, stats: %{str: 1, agi: 1, vit: 0, int: 0, dex: 1, luk: 0}] ++ opts
      )

    mob = build(:mob_state, instance_id: @mob, mob_data: data, map_name: @map, x: 24, y: 20)
    :ok = UnitRegistry.register_unit(:mob, @mob, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, @mob, mob.x, mob.y, @map)
    mob
  end

  defp player(opts \\ []) do
    register(@caster, 20, Keyword.get(opts, :equipment, %{}))
  end

  defp other(equipment), do: register(@other, 22, equipment)

  defp register(id, x, equipment) do
    progression = %{
      job_id: 4049,
      base_level: 90,
      job_level: 1,
      learned_skills: %{@estin => 7, @estun => 7, @esma => 10}
    }

    player =
      build(:player_state,
        character_id: id,
        map_name: @map,
        x: x,
        y: 20,
        stats: %{progression: progression}
      )

    stats = Calculator.calculate_stats(player.stats, id)

    stats = %{
      stats
      | current_state: %{stats.current_state | sp: 500},
        derived_stats: %{stats.derived_stats | max_sp: 500},
        combat_stats: %{stats.combat_stats | matk: 1_000, matk_min: nil, matk_max: nil},
        modifiers: %{stats.modifiers | equipment: equipment}
    }

    player = %{player | stats: stats}
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(id, x, 20, @map)
    player
  end
end
