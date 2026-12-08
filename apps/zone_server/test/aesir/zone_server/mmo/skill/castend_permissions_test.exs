defmodule Aesir.ZoneServer.Mmo.Skill.CastendPermissionsTest do
  # Sync: one test flips the runtime PvP flag of the shared "prontera" map.
  use ExUnit.Case, async: false

  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlBlessing
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHeal
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrection
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmPotionpitcher
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgColdbolt
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrAspersio
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrLexdivina
  alias Aesir.ZoneServer.Mmo.Skills.Professor.PfSoulchange
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.SkillCaster
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok
  end

  describe "combat bans at cast completion" do
    test "a :pvm-banned player's attack skill fails on a monster with the level failure" do
      mob = monster()

      assert castend(player(combat_bans: [:pvm]), mob.instance_id, MgColdbolt) ==
               {:error, :invalid_target}

      assert castend(player(), mob.instance_id, MgColdbolt) == :ok
    end

    test "a :pvp-banned player's Potion Pitcher fails on another player, never on themself" do
      pitcher = player(combat_bans: [:pvp])

      assert castend(pitcher, player().character_id, AmPotionpitcher) ==
               {:error, :invalid_target}

      assert castend(pitcher, pitcher.character_id, AmPotionpitcher) == :ok
    end

    test "Soul Change fails on a party member under the caster's ban or the member's immunity" do
      party = [party_id: 7]
      member = player(party)

      assert castend(player([combat_bans: [:pvp]] ++ party), member.character_id, PfSoulchange) ==
               {:error, :invalid_target}

      assert castend(
               player(party),
               player([attack_immune: true] ++ party).character_id,
               PfSoulchange
             ) ==
               {:error, :invalid_target}

      assert castend(player(party), member.character_id, PfSoulchange) == :ok
    end
  end

  describe "attack immunity at cast completion" do
    test "a player's attack skill fails on an immune player, while Blessing reaches them" do
      immune = player(attack_immune: true)

      assert castend(player(), immune.character_id, MgColdbolt) == {:error, :invalid_target}
      assert castend(player(), immune.character_id, AlBlessing) == :ok
    end

    test "a monster's attack skill fails on an immune player with the level failure" do
      immune = player(attack_immune: true)

      mob =
        monster(target_ref: {:player, immune.character_id}, map_name: "prontera", x: 152, y: 150)

      row = build(:mob_skill_row)

      assert Executor.execute(mob, row, :cast_end) == {:error, :invalid_target}

      assert Targeting.castend_refusal(
               {:mob, mob.instance_id},
               {:unit, player().character_id},
               MgColdbolt.definition()
             ) == nil
    end
  end

  describe "Lex Divina" do
    test "reaches a silenced immune player and lifts the Silence" do
      immune = calculated_player(attack_immune: true)
      :ok = StatusStorage.apply_status(:player, immune.character_id, :sc_silence)
      priest = player()
      target = {:unit, immune.character_id}
      id = immune.character_id

      assert CastConditions.check_target(priest, target, PrLexdivina.definition()) == :ok
      assert castend(priest, id, PrLexdivina) == :ok

      assert {:ok, ^priest} = PrLexdivina.cast(priest, target, 1, PrLexdivina.definition())
      refute StatusStorage.has_status?(:player, id, :sc_silence)
    end

    test "lifts the Silence of a silenced allied homunculus" do
      priest = player()
      gid = homunculus(priest)
      :ok = StatusStorage.apply_status(:homunculus, gid, :sc_silence)
      target = {:unit, {:homunculus, gid}}

      assert CastConditions.check_target(priest, target, PrLexdivina.definition()) == :ok
      assert {:ok, ^priest} = PrLexdivina.cast(priest, target, 1, PrLexdivina.definition())
      refute StatusStorage.has_status?(:homunculus, gid, :sc_silence)
    end

    test "fails on an immune player who is not silenced" do
      assert castend(player(), player(attack_immune: true).character_id, PrLexdivina) ==
               {:error, :invalid_target}
    end

    test "reaches a silenced ally, and Blinding Mist never fails it" do
      ally = player()
      :ok = StatusStorage.apply_status(:player, ally.character_id, :sc_silence)
      :ok = StatusStorage.apply_status(:player, ally.character_id, :sc_fogwall)
      target = {:unit, ally.character_id}

      assert CastConditions.check_target(player(), target, PrLexdivina.definition()) == :ok
      refute Targeting.fogged_out?(target, PrLexdivina.definition(), fn 100 -> 1 end)

      assert CastConditions.check_target(
               player(),
               {:unit, player().character_id},
               PrLexdivina.definition()
             ) == {:error, :invalid_target}
    end
  end

  describe "offensive Heal and Aspersio" do
    test "Heal fails on the undead summon of an immune player and heals nothing" do
      summon = undead_summon(player(attack_immune: true))
      caster = calculated_player()
      reject(&Combat.apply_heal/4)
      reject(&Combat.execute_magic_attack/3)

      assert {:failed, ^caster, :invalid_target} =
               AlHeal.cast(caster, {:unit, summon.instance_id}, 5, AlHeal.definition())
    end

    test "Heal strikes an undead player on a PvP map" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> MapFlags.clear_runtime("prontera", :pvp) end)
      undead = %{status_effects: %{element_override: {:undead, 1}}}
      id = player(stats: build(:player_stats, modifiers: undead)).character_id
      caster = calculated_player()
      reject(&Combat.apply_heal/4)

      expect(Combat, :execute_magic_attack, fn ^caster, ^id, opts ->
        assert opts[:skill_id] == 28
        {:ok, {:player, id}}
      end)

      assert {:ok, ^caster} = AlHeal.cast(caster, {:unit, id}, 5, AlHeal.definition())
    end

    test "Resurrection strikes an undead player on a PvP map" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> MapFlags.clear_runtime("prontera", :pvp) end)
      %{character_id: id} = target = calculated_player()
      undead = put_in(target.stats.modifiers.status_effects[:element_override], {:undead, 1})
      :ok = UnitRegistry.update_unit_state(:player, id, undead)
      caster = calculated_player()

      expect(Combat, :execute_magic_attack, fn ^caster, ^id, opts ->
        assert opts[:skill_id] == 54
        {:ok, {:player, id}}
      end)

      assert {:ok, ^caster} =
               AllResurrection.cast(caster, {:unit, id}, 4, AllResurrection.definition())
    end

    test "Aspersio fails on the undead summon of an immune player and spares its Holy Water" do
      summon = undead_summon(player(attack_immune: true))
      caster = player()
      reject(&Combat.execute_magic_attack/3)
      reject(&StatusInterpreter.apply_status/4)

      assert {:failed, ^caster, :invalid_target, :spare_items} =
               PrAspersio.cast(caster, {:unit, summon.instance_id}, 1, PrAspersio.definition())
    end
  end

  describe "scripted NPC casts" do
    test "Dispell fails on an immune player and keeps their buffs; support still reaches them" do
      npc = SkillCaster.new(2_001, 99, 60, {150, 150}, "prontera")
      plain = calculated_player().character_id
      immune = calculated_player(attack_immune: true).character_id

      for id <- [plain, immune] do
        assert {:ok, ^npc} = Interpreter.npc_cast(npc, :al_incagi, 10, {:unit, id})
      end

      assert {:error, :invalid_target} =
               Interpreter.npc_cast(npc, :sa_dispell, 5, {:unit, immune})

      assert StatusStorage.has_status?(:player, immune, :sc_increaseagi)

      assert {:ok, ^npc} = Interpreter.npc_cast(npc, :sa_dispell, 5, {:unit, plain})
      refute StatusStorage.has_status?(:player, plain, :sc_increaseagi)
    end
  end

  test "an attack skill aimed at another player's homunculus off a versus map is refused" do
    gid = homunculus(player())

    assert CastConditions.check_target(
             player(),
             {:unit, {:homunculus, gid}},
             MgColdbolt.definition()
           ) == {:error, :invalid_target}
  end

  defp castend(caster, target_id, skill),
    do: CastConditions.check_castend_target(caster, {:unit, target_id}, skill.definition())

  defp player(attrs \\ []) do
    {bans, attrs} = Keyword.pop(attrs, :combat_bans, [])
    register(build(:player_state, Map.new([combat_bans: MapSet.new(bans)] ++ attrs)))
  end

  defp calculated_player(attrs \\ []) do
    stats = build(:player_stats, progression: %{base_level: 50, job_level: 1})
    player = build(:player_state, Map.new([stats: stats] ++ attrs))
    register(%{player | stats: Calculator.calculate_stats(player.stats, player.character_id, [])})
  end

  defp register(player) do
    :ok = UnitRegistry.register_player(player, self())
    SpatialIndex.add_unit(:player, player.character_id, 150, 150, "prontera")
    player
  end

  defp homunculus(owner) do
    gid = 800_000 + System.unique_integer([:positive])

    homunculus = %{
      build(:homunculus_state, owner_character_id: owner.character_id)
      | world_gid: gid,
        lifecycle: :active,
        hp: 100,
        map_name: "prontera",
        x: 151,
        y: 150
    }

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
    SpatialIndex.add_unit(:homunculus, gid, 151, 150, "prontera")
    gid
  end

  defp monster(attrs \\ []) do
    mob = build(:mob_state, [instance_id: 900_000 + System.unique_integer([:positive])] ++ attrs)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    mob
  end

  defp undead_summon(owner) do
    mob =
      build(:mob_state,
        instance_id: 900_000 + System.unique_integer([:positive]),
        owner_player_id: owner.character_id
      )

    undead = %{mob | calculated: %{mob.calculated | def_ele: :undead, ele_lv: 1}}
    :ok = UnitRegistry.register_unit(:mob, undead.instance_id, MobState, undead, self())
    undead
  end
end
