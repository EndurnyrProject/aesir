defmodule Aesir.ZoneServer.Mmo.Combat.KaiteReflectionTest do
  @moduledoc """
  The spells Kaite sends back, whom it sends them back to, what the caster takes
  and what a charge pays for, through the real magic paths and ground skills.
  """
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgFirewall
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcEarthquake
  alias Aesir.ZoneServer.Mmo.Skills.Wizard.WzHeavendrive
  alias Aesir.ZoneServer.Mmo.Skills.Wizard.WzStormgust
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.SkillCaster
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @caster 7_201
  @target 7_202
  @bystander 7_203
  @field "prontera"
  @fire_bolt 19
  @boss_modes [:status_immune, :knockback_immune, :detector]

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    test_pid = self()
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
    stub(Resistance, :roll_rate, fn _rate -> false end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(SpecialEffect, :play, fn unit, effect, :area ->
      send(test_pid, {:effect, unit, effect})
      :ok
    end)

    stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
      {:ok, %{damage: 100, is_critical: false}}
    end)

    :ok
  end

  describe "a spell coming from its caster" do
    for path <- [:nuke, :fixed, :splash, :shot] do
      test "a #{path} goes back whole for one charge, whatever its divisions" do
        caster = player(@caster)
        kaite_holder(5)

        strike(unquote(path), caster)

        assert_reflected(100)
        assert_received {:effect, {:player, @target}, :attackenergy2}
        assert charges() == 1

        strike(unquote(path), caster, hit_divisions: -5)
        assert_reflected(100)
        assert_received {:effect, {:player, @target}, :attackenergy2}
        assert charges() == 0

        strike(unquote(path), caster)
        assert_lands(100)
        refute_received {:effect, _unit, _effect}
      end
    end

    test "goes back to a player of any level, a monster or an NPC up to level 80, and never a boss" do
      casters = [
        {fn -> player(@caster, level: 175) end, true},
        {fn -> monster(80) end, true},
        {fn -> monster(81) end, false},
        {fn -> monster(1, @boss_modes) end, false},
        {fn -> npc(80) end, true},
        {fn -> npc(81) end, false}
      ]

      for {caster, reflected?} <- casters do
        kaite_holder(1)
        strike(:nuke, caster.())

        if reflected? do
          assert_received {:packet, %SkillDamage{src_id: @target, target_id: @caster}}
          assert charges() == 0
        else
          assert_received {:packet, %SkillDamage{src_id: @caster, target_id: @target}}
          assert charges() == 1
        end

        refute_received {:packet, %SkillDamage{}}
      end
    end

    test "is its holder's own attack, and no longer its caster's" do
      caster = player(@caster)
      kaite_holder(1)

      assert {_result, false} = Origin.collect_skill_attacks(fn -> strike(:nuke, caster) end)
      assert_receive {@target, :attacked}

      assert {_result, true} = Origin.collect_skill_attacks(fn -> strike(:nuke, caster) end)
      assert_receive {@target, {:unit, {:apply_damage, 100, _source, _info}}}
      refute_received {@target, :attacked}
    end

    test "keeps the charge when the holder's Kaupe leaves nothing of it" do
      caster = player(@caster)
      kaite_holder(1)
      :ok = StatusInterpreter.apply_status(:player, @target, :sc_kaupe, val1: 3)

      strike(:nuke, caster)
      assert_received {:packet, %SkillDamage{target_id: @target, damage: 0}}
      refute StatusStorage.has_status?(:player, @target, :sc_kaupe)
      assert charges() == 1

      strike(:nuke, caster)
      assert_reflected(100)
    end

    test "is reflected by equipment first, which costs no charge" do
      caster = player(@caster)
      kaite_holder(1, equipment: %{magic_damage_return: 100})

      strike(:nuke, caster)
      assert_reflected(100)
      assert charges() == 1
      refute_received {:effect, _unit, _effect}
    end

    test "is not sent back again by the caster's own Kaite" do
      caster = player(@caster)
      :ok = StatusInterpreter.apply_status(:player, @caster, :sc_kaite, val1: 7)
      kaite_holder(1)

      strike(:nuke, caster)
      assert_reflected(100)
      assert %{val2: 2} = StatusStorage.get_status(:player, @caster, :sc_kaite)
    end

    test "is taken whole in classic, and cut by the caster's element, Energy Coat and return reduction in renewal" do
      caster = player(@caster, equipment: %{def_ele: :water, reduce_damage_return: 35})
      :ok = StatusInterpreter.apply_status(:player, @caster, :sc_energycoat)
      kaite_holder(1)

      strike(:nuke, caster, element: :fire)

      # Renewal: 90 percent on Water 1, 30 percent off for 3 SP, 35 percent off:
      # 90 -> 63 -> 41.
      if GameMode.mode() == :renewal do
        assert_reflected(41)
        assert_receive {@caster, {:unit, {:energy_coat_debit, _generation, 3}}}
      else
        assert_reflected(100)
        refute_received {@caster, {:unit, {:energy_coat_debit, _generation, _sp}}}
      end
    end

    test "is caught by the caster's Magic Rod" do
      caster = player(@caster)
      :ok = StatusStorage.apply_status(:player, @caster, :sc_magicrod, val1: 5, val2: 100)
      kaite_holder(1)

      strike(:nuke, caster)

      assert_received {:packet, %SkillDamage{target_id: @caster, damage: 0, missed: true}}
      # A level 1 Fire Bolt costs 12 SP.
      assert_receive {@caster, {:unit, {:restore_sp, 12}}}
      assert charges() == 0
    end

    test "is sent back once when two arrive together on the last charge" do
      caster = player(@caster)

      for _round <- 1..30 do
        kaite_holder(1)

        1..2
        |> Enum.map(fn _ -> Task.async(fn -> strike(:nuke, caster) end) end)
        |> Task.await_many()

        assert_received {:packet, %SkillDamage{src_id: @target, target_id: @caster}}
        assert_received {:packet, %SkillDamage{src_id: @caster, target_id: @target}}
        refute_received {:packet, %SkillDamage{}}
        assert charges() == 0
      end
    end
  end

  describe "a placed field's hit" do
    @tag game_mode: :pre_renewal
    test "classic Storm Gust goes back whole, its freeze coming from the holder" do
      player(@caster, equipment: %{def_ele: :water, reduce_damage_return: 35})
      kaite_holder(1)
      for _hit <- 1..3, do: StatusStorage.increment_storm_gust_counter(:player, @caster)
      stub(Resistance, :roll_rate, fn _rate -> true end)

      storm_gust()

      assert_reflected(100)
      assert charges() == 0
      assert %{source_id: @target} = StatusStorage.get_status(:player, @caster, :sc_freeze)
      refute StatusStorage.has_status?(:player, @target, :sc_freeze)
      # The holder was struck once by a hit that dealt damage.
      assert StatusStorage.storm_gust_counter(:player, @target) == 1
      assert StatusStorage.storm_gust_counter(:player, @caster) == 0
    end

    @tag game_mode: :pre_renewal
    test "a classic Storm Gust hit the caster's Magic Rod catches clears the holder's count" do
      player(@caster)
      :ok = StatusStorage.apply_status(:player, @caster, :sc_magicrod, val1: 5, val2: 100)
      kaite_holder(1)
      StatusStorage.increment_storm_gust_counter(:player, @target)

      storm_gust()

      assert_received {:packet, %SkillDamage{target_id: @caster, damage: 0, missed: true}}
      # A level 1 Storm Gust costs 78 SP.
      assert_receive {@caster, {:unit, {:restore_sp, 78}}}
      assert StatusStorage.storm_gust_counter(:player, @target) == 0
    end

    @tag game_mode: :pre_renewal
    test "each strike of a classic Fire Wall pass takes its own charge, bracing the caster of a Fire holder" do
      player(@caster)
      kaite_holder(5, equipment: %{def_ele: :fire})

      fire_wall()

      for _charge <- 1..2, do: assert_received({:packet, %SkillDamage{target_id: @caster}})
      refute_received {:packet, %SkillDamage{target_id: @caster}}
      assert_received {:packet, %SkillDamage{target_id: @target}}
      assert Endure.tick_active?(:player, @caster)
    end

    @tag game_mode: :pre_renewal
    test "lands on the caster at once, without its attack motion" do
      stub(Config, :delay_battle_damage?, fn -> true end)
      caster = player(@caster)
      kaite_holder(1)

      strike(:shot, caster, delivery: :unit)
      assert_reflected(100)
    end

    @tag game_mode: :pre_renewal
    test "deals a devoted caster its damage directly and still counts as having dealt it" do
      caster = player(@caster)
      devote()
      kaite_holder(1)

      strike(:shot, caster, delivery: :unit)

      assert_receive {@caster, {:unit, {:apply_damage, 0, _source, landed}}}
      assert %{devotion_damage: 100, proc_event: %{counter_effects?: true}} = landed
    end

    @tag game_mode: :renewal
    test "stays on the holder in renewal" do
      player(@caster)
      kaite_holder(5)

      storm_gust()
      fire_wall()

      refute_received {:packet, %SkillDamage{target_id: @caster}}
      assert_received {:packet, %SkillDamage{target_id: @target}}
      assert charges() == 2
    end

    test "Heaven's Drive counts as one, for Kaite and for equipment" do
      caster = player(@caster)
      kaite_holder(1, equipment: %{magic_damage_return: 100})

      definition = WzHeavendrive.definition()
      {:ok, _caster} = WzHeavendrive.cast(caster, {:ground, 103, 100}, 1, definition)

      if GameMode.mode() == :renewal do
        assert_lands(100)
        assert charges() == 1
      else
        assert_reflected(100)
        assert charges() == 0
      end
    end

    test "Earthquake goes back in classic on a lone target, from the field's second strike" do
      monster(80)
      kaite_holder(5)

      group = quake(quake_group())
      assert_received {:packet, %SkillDamage{target_id: @target}}
      assert charges() == 2

      group = quake(group)
      struck = if GameMode.mode() == :renewal, do: @target, else: @caster
      assert_received {:packet, %SkillDamage{target_id: ^struck}}
      left = if GameMode.mode() == :renewal, do: 2, else: 1
      assert charges() == left

      player(@bystander)
      quake(group)
      assert_received {:packet, %SkillDamage{target_id: @target}}
      assert charges() == left
    end
  end

  # The bystander takes the caster under its protection.
  defp devote do
    player(@bystander)
    link = make_ref()

    :ok =
      StatusStorage.apply_status(:player, @caster, :sc_devotion,
        caster_id: @bystander,
        state: %{peer: {:player, @bystander}, link_id: link, range: 14}
      )

    :ok =
      StatusStorage.apply_status(:player, @bystander, :sc_devoted_by,
        caster_id: @bystander,
        state: %{links: %{@caster => %{peer: {:player, @caster}, link_id: link}}}
      )
  end

  defp assert_reflected(damage) do
    assert_received {:packet, %SkillDamage{src_id: @target, target_id: @caster, damage: ^damage}}

    assert_receive {@caster,
                    {:unit, {:apply_damage, ^damage, {:player, @target}, %{reflected: true}}}}

    refute_received {:packet, %SkillDamage{target_id: @target}}
  end

  defp assert_lands(damage) do
    assert_received {:packet, %SkillDamage{src_id: @caster, target_id: @target, damage: ^damage}}
    assert_receive {@target, {:unit, {:apply_damage, ^damage, {:player, @caster}, _hit}}}
    refute_received {:packet, %SkillDamage{target_id: @caster}}
  end

  defp charges do
    case StatusStorage.get_status(:player, @target, :sc_kaite) do
      %{val2: charges} -> charges
      nil -> 0
    end
  end

  defp strike(path, caster, opts \\ [])

  defp strike(:nuke, caster, opts),
    do: MagicAttack.execute_magic_attack(caster, {:player, @target}, spell(opts))

  defp strike(:fixed, caster, opts),
    do: MagicAttack.execute_magic_damage(caster, {:player, @target}, 100, spell(opts))

  defp strike(:splash, caster, opts) do
    opts = Keyword.put(spell(opts), :target_filter, &(&1 == {:player, @target}))
    MagicAttack.execute_magic_splash(caster, {103, 100}, 1, opts)
  end

  defp strike(:shot, caster, opts) do
    MagicAttack.apply_skill_unit_damage(
      PlayerState.to_combatant(caster),
      :player,
      @target,
      @fire_bolt,
      1,
      :neutral,
      100,
      Keyword.put_new(opts, :delivery, :direct)
    )
  end

  defp spell(opts),
    do:
      Keyword.merge(
        [skill_id: @fire_bolt, skill_level: 1, element: :neutral, skip_range: true],
        opts
      )

  defp storm_gust,
    do: WzStormgust.on_unit_hit(field(89, :wz_stormgust), {101, 100}, {:player, @target}, 0)

  defp fire_wall do
    group = %{field(18, :mg_firewall) | interval: 20, state: %{cell_budget: %{{101, 100} => 5}}}
    MgFirewall.on_unit_hit(group, {101, 100}, {:player, @target}, 0)
  end

  defp quake(group) do
    {:ok, group} = NpcEarthquake.on_unit_hit(group, {100, 100}, {:player, @target}, 0)
    group
  end

  defp quake_group, do: %{field(653, :npc_earthquake) | caster_type: :mob, state: %{}}

  defp field(skill_id, name),
    do:
      build(:skill_unit_group,
        skill_id: skill_id,
        skill_name: name,
        level: 1,
        caster_id: @caster,
        caster_type: :player,
        map_name: @field,
        center: {101, 100},
        interval: 450
      )

  defp kaite_holder(level, opts \\ []) do
    holder = player(@target, opts)

    :ok =
      StatusInterpreter.apply_status(:player, @target, :sc_kaite, val1: level, duration: 600_000)

    holder
  end

  defp player(id, opts \\ []) do
    x = %{@caster => 100, @target => 103, @bystander => 101}[id]

    player =
      PlayerStateFixture.build(%{
        character_id: id,
        account_id: id,
        map_name: @field,
        x: x,
        y: 100,
        dir: 0,
        stats: %{
          current_state: %{hp: 1_000, sp: 100},
          derived_stats: %{max_hp: 1_000, max_sp: 100, aspd: 150},
          combat_stats: %CombatStats{},
          progression: %{job_id: 0, base_level: Keyword.get(opts, :level, 1), job_level: 1},
          modifiers: %{equipment: Keyword.get(opts, :equipment, %{})}
        }
      })

    :ok = UnitRegistry.register_player(player, session(id))
    :ok = SpatialIndex.add_player(id, x, 100, @field)
    player
  end

  defp monster(level, modes \\ []) do
    mob =
      build(:mob_state,
        instance_id: @caster,
        mob_data: TestMob.definition(level: level, modes: modes),
        map_name: @field,
        x: 100,
        y: 100
      )

    :ok = UnitRegistry.register_unit(:mob, @caster, MobState, mob, session(@caster))
    :ok = SpatialIndex.add_unit(:mob, @caster, 100, 100, @field)
    mob
  end

  defp npc(level), do: SkillCaster.new(@caster, 10, level, {100, 100}, @field)

  defp session(id) do
    test_pid = self()
    start_supervised!({Task, fn -> relay(id, test_pid) end}, id: make_ref())
  end

  defp relay(id, test_pid) do
    receive do
      {:"$gen_cast", message} -> send(test_pid, {id, message})
      {:skill, {:attacked, _generations}} -> send(test_pid, {id, :attacked})
    end

    relay(id, test_pid)
  end
end
