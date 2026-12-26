defmodule Aesir.ZoneServer.Mmo.Combat.MagicReflectionOrderTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.HighWizard.HwNapalmvulcan
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgFrostdiver
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @caster 7_101
  @target 7_102
  @field "prontera"
  @castle "aldeg_cas01"
  @fire_bolt 19

  setup :set_mimic_from_context
  setup :disable_delay
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    :ok = MapFlags.reload()
    test_pid = self()
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
      {:ok, %{damage: 100, is_critical: false}}
    end)

    :ok
  end

  describe "a spell missing a target immune to magic" do
    for {module, status} <- [{MgFrostdiver, :sc_freeze}, {HwNapalmvulcan, :sc_curse}] do
      test "ends the #{status} it could have given" do
        caster = player(@caster, @field)
        player(@target, @field, %{no_magic_damage: 100})
        :ok = StatusStorage.apply_status(:player, @target, unquote(status))
        :ok = StatusStorage.apply_status(:player, @target, :sc_blind)

        assert {:ok, _caster} =
                 unquote(module).cast(caster, {:unit, @target}, 5, unquote(module).definition())

        assert_received {:packet, %SkillDamage{damage: 0, missed: true}}
        refute StatusStorage.has_status?(:player, @target, unquote(status))
        assert StatusStorage.has_status?(:player, @target, :sc_blind)
      end
    end
  end

  describe "what the spell's target does before reflecting it" do
    for path <- [:nuke, :fixed, :splash, :shot] do
      test "its Lex Aeterna doubles a #{path} and is spent, the caster's is not" do
        caster = player(@caster, @field)
        player(@target, @field, %{magic_damage_return: 100})
        :ok = StatusInterpreter.apply_status(:player, @target, :sc_aeterna)
        :ok = StatusInterpreter.apply_status(:player, @caster, :sc_aeterna)

        strike(unquote(path), caster)

        assert_reflected(200)
        refute StatusStorage.has_status?(:player, @target, :sc_aeterna)
        assert StatusStorage.has_status?(:player, @caster, :sc_aeterna)
      end
    end

    test "its magic reduction cuts the spell the caster takes back" do
      caster = player(@caster, @field)
      player(@target, @field, %{magic_damage_return: 100, no_magic_damage: 30})

      strike(:fixed, caster)
      assert_reflected(70)
    end

    test "its Kyrie Eleison is spent by the spell, which passes through it whole" do
      caster = player(@caster, @field)
      player(@target, @field, %{magic_damage_return: 100})
      :ok = StatusInterpreter.apply_status(:player, @target, :sc_kyrie, val2: 1_000, val3: 5)

      strike(:fixed, caster)
      assert_reflected(100)

      assert %{state: %{shield_hp: 900, hits_remaining: 4}} =
               StatusStorage.get_status(:player, @target, :sc_kyrie)
    end

    test "a status that stops the whole spell leaves nothing to reflect or roll" do
      caster = player(@caster, @field)
      player(@target, @field, %{magic_damage_return: 35})
      :ok = StatusStorage.apply_status(:player, @target, :sc_dodge, val1: 1)
      reject(&Resistance.roll_success/1)

      tumbling_seed = Enum.find(1..1_000, &(:rand.seed(:exsss, &1) && :rand.uniform(100) <= 20))
      :rand.seed(:exsss, tumbling_seed)
      strike(:fixed, caster)

      assert_received {:packet, %SkillDamage{target_id: @target, damage: 0}}
      assert_receive {@target, {:unit, {:apply_damage, 0, {:player, @caster}, _}}}
      refute_receive {@caster, {:unit, {:apply_damage, _, _, _}}}, 20
    end

    test "the siege rate applies once, for the target" do
      caster = player(@caster, @castle)
      player(@target, @castle, %{magic_damage_return: 100})
      :ok = StatusInterpreter.apply_status(:player, @target, :sc_aeterna)

      strike(:fixed, caster)
      # 100 doubled, then 60 percent.
      assert_reflected(120)
    end

    test "the caster's vanish still drains the target of a reflected spell" do
      caster = player(@caster, @field, vanish())
      player(@target, @field, %{magic_damage_return: 100})

      strike(:fixed, caster)
      assert_receive {@target, {:unit, {:apply_vanish, 10, 10, {:player, @caster}}}}
      assert_reflected(100)
    end

    test "the caster's vanish drains the target before its Magic Rod restores SP" do
      caster = player(@caster, @field, vanish())
      player(@target, @field)
      :ok = StatusStorage.apply_status(:player, @target, :sc_magicrod, val1: 5, val2: 100)

      strike(:splash, caster)
      assert_received {:packet, %SkillDamage{target_id: @target, damage: 0, missed: true}}

      # From 100 of 100 SP: down 10, then up by the spell's 12 to the full 100.
      # Restoring first would be lost to the cap and leave 90.
      assert_receive {@target, {:unit, first}}
      assert_receive {@target, {:unit, second}}
      assert [first, second] == [{:apply_vanish, 10, 10, {:player, @caster}}, {:restore_sp, 12}]
    end
  end

  describe "what the caster takes back" do
    test "ignores its own magic reduction, and its Kyrie Eleison and Assumptio stay unspent" do
      caster = player(@caster, @field, %{no_magic_damage: 50, magic_damage_return: 100})
      player(@target, @field, %{magic_damage_return: 100})

      :ok = StatusInterpreter.apply_status(:player, @caster, :sc_kyrie, val2: 1_000, val3: 5)
      strike(:fixed, caster)
      assert_reflected(100)

      assert %{state: %{shield_hp: 1_000, hits_remaining: 5}} =
               StatusStorage.get_status(:player, @caster, :sc_kyrie)

      :ok = StatusInterpreter.apply_status(:player, @caster, :sc_assumptio, val1: 5)
      strike(:fixed, caster)
      assert_reflected(100)
    end

    test "is cut by its element, its Energy Coat for SP, then its return reduction" do
      caster = player(@caster, @field, %{def_ele: :water, reduce_damage_return: 35})
      player(@target, @field, %{magic_damage_return: 100})
      :ok = StatusInterpreter.apply_status(:player, @caster, :sc_energycoat)

      strike(:fixed, caster, element: :fire)

      # Fire on Water 1 is 90 percent in renewal and 50 in classic. A full SP bar
      # pays 3 percent of it and takes 30 percent off, then 35 percent goes:
      # 90 -> 63 -> 41, 50 -> 35 -> 23.
      assert_reflected(if GameMode.mode() == :renewal, do: 41, else: 23)
      assert_receive {@caster, {:unit, {:energy_coat_debit, _generation, 3}}}
    end

    test "still charges its Energy Coat when its element leaves nothing" do
      caster = player(@caster, @field, %{def_ele: :holy})
      player(@target, @field, %{magic_damage_return: 100})
      :ok = StatusInterpreter.apply_status(:player, @caster, :sc_energycoat)

      strike(:fixed, caster, element: :holy)

      assert_reflected(0)
      assert_receive {@caster, {:unit, {:energy_coat_debit, _generation, 3}}}
    end

    test "is at least one per division of a spell the siege rate cut below that" do
      caster = player(@caster, @castle)
      player(@target, @castle, %{magic_damage_return: 100})

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
        {:ok, %{damage: 1, is_critical: false}}
      end)

      # Five divisions of 1 leave 3 at the 60 percent siege rate.
      strike(:nuke, caster, hit_divisions: 5)
      assert_reflected(5)
    end
  end

  defp assert_reflected(damage) do
    assert_received {:packet, %SkillDamage{src_id: @target, target_id: @caster, damage: ^damage}}

    assert_receive {@caster,
                    {:unit, {:apply_damage, ^damage, {:player, @target}, %{reflected: true}}}}

    refute_receive {@target, {:unit, {:apply_damage, _, _, _}}}, 20
  end

  defp vanish do
    magic = BattleFlags.build(:magic, :long, true)

    %{
      {:hp_vanish_rate, magic} => 1_000,
      {:hp_vanish_percent, magic} => 10,
      {:sp_vanish_rate, magic} => 1_000,
      {:sp_vanish_percent, magic} => 10
    }
  end

  defp strike(path, caster, opts \\ [])

  defp strike(:nuke, caster, opts),
    do: MagicAttack.execute_magic_attack(caster, {:player, @target}, spell(opts))

  defp strike(:fixed, caster, opts),
    do: MagicAttack.execute_magic_damage(caster, {:player, @target}, 100, spell(opts))

  defp strike(:splash, caster, opts),
    do:
      MagicAttack.execute_magic_splash(
        caster,
        {101, 100},
        1,
        Keyword.put(spell(opts), :target_filter, &(&1 == {:player, @target}))
      )

  defp strike(:shot, caster, opts),
    do:
      MagicAttack.apply_skill_unit_damage(
        PlayerState.to_combatant(caster),
        :player,
        @target,
        @fire_bolt,
        1,
        :neutral,
        100,
        Keyword.put(opts, :delivery, :direct)
      )

  defp spell(opts),
    do:
      Keyword.merge(
        [skill_id: @fire_bolt, skill_level: 1, element: :neutral, skip_range: true],
        opts
      )

  defp player(id, map, equipment \\ %{}) do
    x = if id == @caster, do: 100, else: 101

    player =
      PlayerStateFixture.build(%{
        character_id: id,
        account_id: id,
        map_name: map,
        x: x,
        y: 100,
        stats: %{
          progression: %{base_level: 99},
          current_state: %{hp: 1_000, sp: 100},
          derived_stats: %{max_hp: 1_000, max_sp: 100, aspd: 150},
          combat_stats: %CombatStats{},
          modifiers: %{equipment: equipment}
        }
      })

    test_pid = self()
    pid = start_supervised!({Task, fn -> relay(id, test_pid) end}, id: make_ref())
    :ok = UnitRegistry.register_player(player, pid)
    :ok = SpatialIndex.add_player(id, x, 100, map)
    player
  end

  defp relay(id, test_pid) do
    receive do
      {:"$gen_cast", message} -> send(test_pid, {id, message})
    end

    relay(id, test_pid)
  end
end
