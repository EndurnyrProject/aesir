defmodule Aesir.ZoneServer.Mmo.Skill.TargetingTest do
  use ExUnit.Case, async: false

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = MapFlags.reload()
  end

  defp player(id, attrs \\ %{}) do
    Map.merge(
      %{
        character_id: id,
        party_id: 0,
        guild_id: 0,
        action_state: :idle,
        stats: %{current_state: %{hp: 100}}
      },
      attrs
    )
  end

  defp mob(id, attrs \\ %{}) do
    Map.merge(%{instance_id: id, hp: 100, is_dead: false}, attrs)
  end

  defp homunculus(world_gid, owner_id, attrs \\ %{}) do
    Map.merge(
      %{
        owner_character_id: owner_id,
        world_gid: world_gid,
        map_name: "prontera",
        hp: 100,
        action_state: :idle
      },
      attrs
    )
  end

  defp combatant_homunculus(world_gid, owner_id, attrs \\ %{}) do
    Combatant.new!(
      Map.merge(
        %{
          unit_type: :homunculus,
          unit_id: world_gid,
          social_root: {:player, owner_id},
          reward_root: {:player, owner_id},
          map_name: "prontera",
          party_id: 0,
          guild_id: 0
        },
        attrs
      )
    )
  end

  defp register_owner(owner_id, party_id, guild_id) do
    state = %PlayerState{character_id: owner_id, party_id: party_id, guild_id: guild_id}
    :ok = UnitRegistry.register_unit(:player, owner_id, PlayerState, state, self())
  end

  test "a binary map with :pvp set is a versus map" do
    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    assert Targeting.versus_map?("prontera")
  end

  test "a binary map with :gvg set is a versus map" do
    :ok = MapFlags.set_runtime("prontera", :gvg, true)
    assert Targeting.versus_map?("prontera")
  end

  test "a binary map with no versus flag set is not a versus map" do
    refute Targeting.versus_map?("prontera")
  end

  test "a non-binary input is never a versus map" do
    refute Targeting.versus_map?(:prontera)
  end

  test "another player is not a valid target until PvP map modes exist" do
    assert {:error, :invalid_target} = Targeting.validate_enemy(player(1000), player(2000))
  end

  test "self is never an enemy" do
    assert {:error, :invalid_target} = Targeting.validate_enemy(player(1000), player(1000))
  end

  test "members of the same nonzero party are not enemies" do
    assert {:error, :invalid_target} =
             Targeting.validate_enemy(
               player(1000, %{party_id: 10}),
               player(2000, %{party_id: 10})
             )
  end

  test "members of the same nonzero guild are not enemies" do
    assert {:error, :invalid_target} =
             Targeting.validate_enemy(
               player(1000, %{guild_id: 20}),
               player(2000, %{guild_id: 20})
             )
  end

  test "a living mob is an enemy of a player" do
    assert :ok = Targeting.validate_enemy(player(1000), mob(2000))
  end

  test "a mob may still target a living player" do
    assert :ok = Targeting.validate_enemy(mob(1000), player(2000))
  end

  test "a mob is never a valid target for another mob" do
    assert {:error, :invalid_target} = Targeting.validate_enemy(mob(1000), mob(2000))
  end

  test "dead players and mobs are not enemies" do
    assert {:error, :target_dead} =
             Targeting.validate_enemy(player(1000), player(2000, %{action_state: :dead}))

    assert {:error, :target_dead} =
             Targeting.validate_enemy(player(1000), mob(2000, %{hp: 0, is_dead: true}))
  end

  describe "versus context resolution" do
    test "two unrelated players are enemies on a :pvp map" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)

      assert :ok =
               Targeting.validate_enemy(
                 player(1000, %{map_name: "prontera"}),
                 player(2000, %{map_name: "prontera"})
               )
    end

    test "same-party players are protected on :pvp until :pvp_noparty" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)

      attacker = player(1000, %{map_name: "prontera", party_id: 10})
      target = player(2000, %{map_name: "prontera", party_id: 10})

      assert {:error, :invalid_target} = Targeting.validate_enemy(attacker, target)

      :ok = MapFlags.set_runtime("prontera", :pvp_noparty, true)
      assert :ok = Targeting.validate_enemy(attacker, target)
    end

    test "same-guild players are protected on :pvp until :pvp_noguild" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)

      attacker = player(1000, %{map_name: "prontera", guild_id: 20})
      target = player(2000, %{map_name: "prontera", guild_id: 20})

      assert {:error, :invalid_target} = Targeting.validate_enemy(attacker, target)

      :ok = MapFlags.set_runtime("prontera", :pvp_noguild, true)
      assert :ok = Targeting.validate_enemy(attacker, target)
    end

    test ":gvg takes precedence over :pvp and protects same party/guild unconditionally" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      :ok = MapFlags.set_runtime("prontera", :gvg, true)
      :ok = MapFlags.set_runtime("prontera", :pvp_noparty, true)
      :ok = MapFlags.set_runtime("prontera", :pvp_noguild, true)

      assert {:error, :invalid_target} =
               Targeting.validate_enemy(
                 player(1000, %{map_name: "prontera", party_id: 10}),
                 player(2000, %{map_name: "prontera", party_id: 10})
               )

      assert {:error, :invalid_target} =
               Targeting.validate_enemy(
                 player(3000, %{map_name: "prontera", guild_id: 20}),
                 player(4000, %{map_name: "prontera", guild_id: 20})
               )

      assert :ok =
               Targeting.validate_enemy(
                 player(5000, %{map_name: "prontera", guild_id: 20}),
                 player(6000, %{map_name: "prontera", guild_id: 30})
               )
    end

    test "GvG noparty removes party protection only while GvG is active" do
      attacker = player(1000, %{map_name: "prontera", party_id: 10})
      target = player(2000, %{map_name: "prontera", party_id: 10})

      :ok = MapFlags.set_runtime("prontera", :gvg_noparty, true)
      assert {:error, :invalid_target} = Targeting.validate_enemy(attacker, target)

      :ok = MapFlags.set_runtime("prontera", :gvg, true)
      assert :ok = Targeting.validate_enemy(attacker, target)

      :ok = MapFlags.clear_runtime("prontera", :gvg_noparty)
      assert {:error, :invalid_target} = Targeting.validate_enemy(attacker, target)
    end

    test "non-binary or missing map names resolve to :off" do
      for map_name <- [nil, :prontera] do
        assert {:error, :invalid_target} =
                 Targeting.validate_enemy(
                   player(1000, %{map_name: map_name}),
                   player(2000, %{map_name: map_name})
                 )
      end
    end
  end

  describe "homunculus owner enrichment" do
    test "a homunculus inherits its owner's party and guild" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      register_owner(900, 10, 20)

      party_ally = player(1000, %{map_name: "prontera", party_id: 10})
      guild_ally = player(1100, %{map_name: "prontera", guild_id: 20})
      stranger = player(2000, %{map_name: "prontera"})
      companion = homunculus(500, 900)

      assert {:error, :invalid_target} = Targeting.validate_enemy(party_ally, companion)
      assert {:error, :invalid_target} = Targeting.validate_enemy(guild_ally, companion)
      assert :ok = Targeting.validate_enemy(stranger, companion)
    end

    test "a homunculus whose owner vanished is treated as unaffiliated" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)

      party_member = player(1000, %{map_name: "prontera", party_id: 10})
      companion = homunculus(500, 900)

      assert :ok = Targeting.validate_enemy(party_member, companion)
    end

    test "an owner and their own homunculus are never enemies, even on a versus map" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)

      owner = player(900, %{map_name: "prontera"})
      companion = homunculus(500, 900)

      assert {:error, :invalid_target} = Targeting.validate_enemy(owner, companion)
    end

    test "a production-shaped %Combatant{} homunculus inherits its owner's party and guild" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      register_owner(900, 10, 20)

      party_ally = player(1000, %{map_name: "prontera", party_id: 10})
      guild_ally = player(1100, %{map_name: "prontera", guild_id: 20})
      stranger = player(2000, %{map_name: "prontera"})
      companion = combatant_homunculus(500, 900)

      assert {:error, :invalid_target} = Targeting.validate_enemy(party_ally, companion)
      assert {:error, :invalid_target} = Targeting.validate_enemy(guild_ally, companion)
      assert :ok = Targeting.validate_enemy(stranger, companion)
    end

    test "a production-shaped homunculus whose owner vanished is forced to 0/0 affiliation" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)

      party_member = player(1000, %{map_name: "prontera", party_id: 10})
      companion = combatant_homunculus(500, 900, %{party_id: 10, guild_id: 20})

      assert :ok = Targeting.validate_enemy(party_member, companion)
    end
  end

  describe "ground_allies/4" do
    alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
    alias Aesir.ZoneServer.Mmo.StatusStorage
    alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
    alias Aesir.ZoneServer.Unit.Mob.MobState
    alias Aesir.ZoneServer.Unit.SpatialIndex

    defp place(type, id, module, state, {x, y}) do
      :ok = UnitRegistry.register_unit(type, id, module, state, self())
      :ok = SpatialIndex.add_unit(type, id, x, y, "prontera")
    end

    defp standing(id, attrs) do
      struct(
        PlayerState,
        Map.merge(
          %{
            character_id: id,
            map_name: "prontera",
            action_state: :idle,
            stats: %{current_state: %{hp: 100}}
          },
          attrs
        )
      )
    end

    defp monster(id, {x, y}) do
      spawn = %MobSpawn{
        mob: 1002,
        amount: 1,
        respawn_time: 0,
        spawn_area: %MobSpawn.SpawnArea{x: x, y: y}
      }

      MobState.new(id, Aesir.TestMob.definition(), spawn, "prontera", x, y)
    end

    test "selects self, party members and their homunculi inside the square" do
      caster = standing(1, %{party_id: 7})
      place(:player, 1, PlayerState, caster, {100, 100})
      place(:player, 2, PlayerState, standing(2, %{party_id: 7}), {103, 97})
      place(:player, 3, PlayerState, standing(3, %{party_id: 7}), {104, 100})
      place(:player, 4, PlayerState, standing(4, %{party_id: 7, action_state: :dead}), {101, 100})

      place(
        :player,
        5,
        PlayerState,
        standing(5, %{party_id: 7, invincible_timer: make_ref()}),
        {99, 100}
      )

      place(:player, 6, PlayerState, standing(6, %{}), {100, 101})

      companion =
        build(:homunculus_state,
          id: 1,
          class_id: 6001,
          name: "Lif",
          world_gid: 500,
          owner_character_id: 2,
          map_name: "prontera",
          hp: 100
        )

      place(:homunculus, 500, HomunculusState, companion, {102, 102})

      selected = Targeting.ground_allies(caster, "prontera", {100, 100}, 3)

      assert Enum.sort(selected) == [{:homunculus, 500}, {:player, 1}, {:player, 2}]
    end

    test "GvG noparty excludes party-only ground allies but preserves self and guild" do
      caster = standing(1, %{party_id: 7, guild_id: 3})
      place(:player, 1, PlayerState, caster, {100, 100})
      place(:player, 2, PlayerState, standing(2, %{party_id: 7}), {101, 100})
      place(:player, 3, PlayerState, standing(3, %{party_id: 7, guild_id: 3}), {102, 100})
      :ok = MapFlags.set_runtime("prontera", :gvg, true)

      assert Enum.sort(Targeting.ground_allies(caster, "prontera", {100, 100}, 3)) ==
               [{:player, 1}, {:player, 2}, {:player, 3}]

      :ok = MapFlags.set_runtime("prontera", :gvg_noparty, true)

      assert Enum.sort(Targeting.ground_allies(caster, "prontera", {100, 100}, 3)) ==
               [{:player, 1}, {:player, 3}]
    end

    test "a hidden party member is still selected, a GM-invisible one is not" do
      caster = standing(1, %{party_id: 7})
      place(:player, 1, PlayerState, caster, {100, 100})
      place(:player, 2, PlayerState, standing(2, %{party_id: 7}), {101, 100})
      place(:player, 3, PlayerState, standing(3, %{party_id: 7, option: 64}), {102, 100})
      :ok = StatusStorage.apply_status(:player, 2, :sc_hiding, val1: 1)

      assert Enum.sort(Targeting.ground_allies(caster, "prontera", {100, 100}, 3)) ==
               [{:player, 1}, {:player, 2}]
    end

    test "counts a monster the caster owns as its own" do
      caster = standing(1, %{})
      place(:player, 1, PlayerState, caster, {100, 100})

      sphere = %{monster(900, {101, 101}) | owner_player_id: 1}
      place(:mob, 900, MobState, sphere, {101, 101})
      place(:mob, 901, MobState, monster(901, {99, 99}), {99, 99})

      assert Enum.sort(Targeting.ground_allies(caster, "prontera", {100, 100}, 3)) ==
               [{:mob, 900}, {:player, 1}]
    end
  end

  describe "invincible players" do
    alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHeal
    alias Aesir.ZoneServer.Mmo.Skills.Mage.MgColdbolt
    alias Aesir.ZoneServer.Mmo.Skills.Priest.PrLexdivina
    alias Aesir.ZoneServer.Mmo.StatusStorage

    setup do
      target = %PlayerState{
        character_id: 9_951,
        action_state: :idle,
        stats: %{current_state: %{hp: 100}},
        invincible_timer: make_ref()
      }

      :ok = UnitRegistry.register_unit(:player, 9_951, PlayerState, target, self())
      %{target: target}
    end

    test "are refused as enemies, though the relation alone holds", %{target: target} do
      assert {:error, :target_invincible} = Targeting.validate_enemy(mob(1000), target)
      assert :ok = Targeting.validate_enemy_relation(mob(1000), target)
    end

    test "fail an attack skill at its completion, never a support skill" do
      assert Targeting.castend_refused?({:unit, 9_951}, MgColdbolt.definition())
      refute Targeting.castend_refused?({:unit, 9_951}, AlHeal.definition())
      assert Targeting.castend_refused?({:unit, 9_951}, PrLexdivina.definition())
    end

    test "fail a party-only or guild-only support skill unless cast on oneself" do
      alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmPotionpitcher
      alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFlamelauncher

      assert Targeting.castend_refused?(
               {:player, 1},
               {:unit, 9_951},
               AmPotionpitcher.definition()
             )

      assert Targeting.castend_refused?(
               {:mob, 9_951},
               {:unit, 9_951},
               SaFlamelauncher.definition()
             )

      refute Targeting.castend_refused?(
               {:player, 9_951},
               {:unit, 9_951},
               AmPotionpitcher.definition()
             )

      refute Targeting.castend_refused?({:player, 1}, {:unit, 9_951}, AlHeal.definition())
    end

    test "are out of reach of a ground unit's on-enter effect" do
      alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlPneuma

      refute Targeting.placement_reaches?(AlPneuma.definition(), {:player, 9_951})
      refute Targeting.placement_reaches?(-1, {:player, 9_951})
    end

    test "Lex Divina still reaches a silenced one" do
      :ok = StatusStorage.apply_status(:player, 9_951, :sc_silence)

      refute Targeting.castend_refused?({:unit, 9_951}, PrLexdivina.definition())
    end
  end

  describe "fogged_out?/3" do
    alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHeal
    alias Aesir.ZoneServer.Mmo.Skills.Mage.MgColdbolt
    alias Aesir.ZoneServer.Mmo.Skills.Professor.PfSoulchange
    alias Aesir.ZoneServer.Mmo.StatusStorage

    setup do
      :ok = UnitRegistry.register_unit(:mob, 9_901, PlayerState, mob(9_901), self())
      :ok = StatusStorage.apply_status(:mob, 9_901, :sc_fogwall)
      :ok
    end

    test "an attack-type skill aimed at a fog holder fails three times in four" do
      assert Targeting.fogged_out?({:unit, 9_901}, MgColdbolt.definition(), fn 100 -> 75 end)
      refute Targeting.fogged_out?({:unit, 9_901}, MgColdbolt.definition(), fn 100 -> 76 end)
      assert Targeting.fogged_out?({:unit, 9_901}, PfSoulchange.definition(), fn 100 -> 1 end)
    end

    test "support skills and targets outside the fog are unaffected" do
      refute Targeting.fogged_out?({:unit, 9_901}, AlHeal.definition(), fn 100 -> 1 end)
      refute Targeting.fogged_out?({:unit, 4_242}, MgColdbolt.definition(), fn 100 -> 1 end)
      refute Targeting.fogged_out?(:self, MgColdbolt.definition(), fn 100 -> 1 end)
    end
  end

  describe "validate_skill_use/4" do
    import Bitwise

    alias Aesir.ZoneServer.Mmo.Option
    alias Aesir.ZoneServer.Mmo.Skill.Definition
    alias Aesir.ZoneServer.Mmo.Skill.Origin
    alias Aesir.ZoneServer.Mmo.StatusStorage

    @phases [:cast_begin, :cast_end, :splash]

    defp skill(attrs \\ []) do
      [id: 5, name: :sm_bash, display_name: "Bash", max_level: 1]
      |> Keyword.merge(attrs)
      |> Definition.build!(__MODULE__)
    end

    defp player_target(id, option \\ 0) do
      :ok =
        UnitRegistry.register_unit(
          :player,
          id,
          PlayerState,
          %PlayerState{character_id: id, option: option},
          self()
        )

      build(:player_combatant, unit_id: id)
    end

    defp caster(attrs \\ []) do
      build(:mob_combatant, unit_id: 9_801)
      |> Map.merge(Map.new(attrs))
    end

    defp check(caster, target, definition, phases \\ @phases),
      do: Enum.map(phases, &Targeting.validate_skill_use(caster, target, definition, &1))

    test "Hiding blocks every phase unless the skill reaches hidden targets" do
      target = player_target(9_802)
      :ok = StatusStorage.apply_status(:player, 9_802, :sc_hiding)

      assert check(caster(), target, skill()) == List.duplicate({:error, :target_concealed}, 3)
      assert check(nil, target, skill()) == List.duplicate({:error, :target_concealed}, 3)
      assert check(caster(), target, skill(target_hidden: true)) == [:ok, :ok, :ok]
    end

    test "Cloaking blocks only the cast begin, even for a TargetHidden skill" do
      target = player_target(9_803)
      :ok = StatusStorage.apply_status(:player, 9_803, :sc_cloaking)

      assert check(caster(), target, skill()) == [{:error, :target_concealed}, :ok, :ok]

      assert check(caster(), target, skill(target_hidden: true)) ==
               [{:error, :target_concealed}, :ok, :ok]
    end

    test "a boss or a detector sees a concealed player, but not a GM-invisible one" do
      target = player_target(9_804)
      :ok = StatusStorage.apply_status(:player, 9_804, :sc_hiding)

      assert check(caster(class: :boss), target, skill()) == [:ok, :ok, :ok]
      assert check(caster(detector: true), target, skill()) == [:ok, :ok, :ok]

      invisible = player_target(9_805, Option.id(:invisible) ||| Option.id(:riding))

      assert check(caster(class: :boss, detector: true), invisible, skill(target_hidden: true)) ==
               List.duplicate({:error, :target_concealed}, 3)
    end

    test "a hidden non-player is seen only by a detector" do
      target = build(:mob_combatant, unit_id: 9_806)
      :ok = StatusStorage.apply_status(:mob, 9_806, :sc_hiding)

      assert check(caster(class: :boss), target, skill()) ==
               List.duplicate({:error, :target_concealed}, 3)

      assert check(caster(detector: true), target, skill()) == [:ok, :ok, :ok]
    end

    test "unit placement checks only the target's Hiding against TargetHidden" do
      hidden = player_target(9_807)
      :ok = StatusStorage.apply_status(:player, 9_807, :sc_hiding)
      cloaked = player_target(9_808)
      :ok = StatusStorage.apply_status(:player, 9_808, :sc_cloaking)
      boss = caster(class: :boss, detector: true)

      assert Targeting.validate_skill_use(boss, hidden, skill(), :unit_place) ==
               {:error, :target_concealed}

      assert Targeting.validate_skill_use(nil, hidden, skill(target_hidden: true), :unit_place) ==
               :ok

      assert Targeting.validate_skill_use(nil, cloaked, skill(), :unit_place) == :ok
    end

    test "a caster targeting itself is never concealed from itself" do
      target = player_target(9_809)
      :ok = StatusStorage.apply_status(:player, 9_809, :sc_hiding)

      assert check(target, target, skill(allow_when_hidden: true)) == [:ok, :ok, :ok]
    end

    test "a recipient check refuses a caster that cannot act, but not one waiting to petrify" do
      target = player_target(9_812)

      :ok = StatusStorage.apply_status(:mob, 9_801, :sc_stun)
      assert check(caster(), target, skill()) == [:ok, :ok, {:error, :caster_restricted}]

      :ok = StatusStorage.remove_status(:mob, 9_801, :sc_stun)
      :ok = StatusStorage.apply_status(:mob, 9_801, :sc_stonewait)
      assert check(caster(), target, skill()) == [:ok, :ok, :ok]
    end

    test "a hidden player's splash lands only for a skill usable while hidden" do
      caster = player_target(9_813)
      :ok = StatusStorage.apply_status(:player, 9_813, :sc_hiding)
      target = build(:mob_combatant, unit_id: 9_814)

      assert Targeting.validate_skill_use(caster, target, skill(), :splash) ==
               {:error, :caster_restricted}

      assert Targeting.validate_skill_use(caster, target, skill(allow_when_hidden: true), :splash) ==
               :ok
    end

    test "Storm Gust and Frost Nova pass over a frozen recipient" do
      target = player_target(9_815)
      :ok = StatusStorage.apply_status(:player, 9_815, :sc_freeze)

      for id <- [88, 89] do
        assert check(caster(), target, skill(id: id)) ==
                 List.duplicate({:error, :target_restricted}, 3)
      end

      assert check(caster(), target, skill()) == [:ok, :ok, :ok]
    end

    @tag game_mode: :pre_renewal
    test "classic Roki's Weil locks a splash except for the skill the caster is item-casting" do
      caster = player_target(9_816)
      :ok = StatusStorage.apply_status(:player, 9_816, :sc_rokisweil)
      target = build(:mob_combatant, unit_id: 9_817)
      item = %{invocation: :item, autocast_flag?: false}
      splash = fn -> Targeting.validate_skill_use(caster, target, skill(), :splash) end

      assert splash.() == {:error, :caster_restricted}

      assert Origin.with_skill(:sm_bash, {:player, 9_816}, item, splash) == :ok

      assert Origin.with_skill(:mg_firebolt, {:player, 9_816}, item, splash) ==
               {:error, :caster_restricted}

      assert Origin.with_skill(:sm_bash, {:player, 9_818}, item, splash) ==
               {:error, :caster_restricted}

      assert Origin.with_skill(:sm_bash, {:player, 9_816}, %{item | invocation: :normal}, splash) ==
               {:error, :caster_restricted}

      assert Origin.with_skill(:sm_bash, {:player, 9_816}, splash) == {:error, :caster_restricted}
    end

    @tag game_mode: :renewal
    test "renewal has no Roki's Weil lock" do
      caster = player_target(9_819)
      :ok = StatusStorage.apply_status(:player, 9_819, :sc_rokisweil)
      target = build(:mob_combatant, unit_id: 9_820)

      assert Targeting.validate_skill_use(caster, target, skill(), :splash) == :ok
    end

    @tag game_mode: :pre_renewal
    test "classic Pressure never reaches a hidden target after the cast begins" do
      target = player_target(9_810)
      :ok = StatusStorage.apply_status(:player, 9_810, :sc_hiding)
      pressure = skill(id: 367, name: :pa_pressure)

      assert check(caster(class: :boss), target, pressure) ==
               [:ok, {:error, :target_concealed}, {:error, :target_concealed}]
    end

    test "Lex Aeterna cannot be aimed at a frozen or petrified target in any phase" do
      lex = skill(id: 78, name: :pr_lexaeterna)

      for {id, status} <- [{9_821, :sc_freeze}, {9_822, :sc_stone}] do
        target = player_target(id)
        :ok = StatusStorage.apply_status(:player, id, status)

        assert check(caster(), target, lex) == List.duplicate({:error, :target_restricted}, 3)
      end
    end

    @tag game_mode: :renewal
    test "renewal Pressure follows the ordinary rule" do
      target = player_target(9_811)
      :ok = StatusStorage.apply_status(:player, 9_811, :sc_hiding)
      pressure = skill(id: 367, name: :pa_pressure)

      assert check(caster(class: :boss), target, pressure) == [:ok, :ok, :ok]
    end
  end

  describe "validate_cast_completion/3" do
    alias Aesir.ZoneServer.Mmo.Skill.Definition
    alias Aesir.ZoneServer.Mmo.StatusStorage

    @caster_id 9_841

    defp completing(attrs) do
      [id: 5, name: :sm_bash, display_name: "Bash", max_level: 1]
      |> Keyword.merge(attrs)
      |> Definition.build!(__MODULE__)
    end

    defp damage_cast, do: completing(target_type: :target_enemy, damage_type: :damage)

    defp mob_caster, do: build(:mob_combatant, unit_id: @caster_id)

    defp player_caster(id) do
      :ok =
        UnitRegistry.register_unit(
          :player,
          id,
          PlayerState,
          %PlayerState{character_id: id},
          self()
        )

      build(:player_combatant, unit_id: id)
    end

    test "a stunned, frozen, sleeping or petrified caster fails only a damage cast" do
      for status <- [:sc_stun, :sc_freeze, :sc_sleep, :sc_stone] do
        :ok = StatusStorage.apply_status(:mob, @caster_id, status)

        assert Targeting.validate_cast_completion(mob_caster(), damage_cast()) ==
                 {:error, :caster_restricted}

        for no_damage <- [
              completing(target_type: :target_enemy, damage_type: :no_damage),
              completing(target_type: :target_ally, damage_type: :damage),
              completing(target_type: :self, damage_type: :damage),
              completing(target_type: :ground, damage_type: :damage)
            ] do
          assert Targeting.validate_cast_completion(mob_caster(), no_damage) == :ok
        end

        :ok = StatusStorage.remove_status(:mob, @caster_id, status)
      end
    end

    test "waiting to petrify or silenced never fails a completing cast" do
      for status <- [:sc_stonewait, :sc_silence] do
        :ok = StatusStorage.apply_status(:mob, @caster_id, status)
        assert Targeting.validate_cast_completion(mob_caster(), damage_cast()) == :ok
        :ok = StatusStorage.remove_status(:mob, @caster_id, status)
      end
    end

    test "playing dead fails every cast but Play Dead itself" do
      caster = player_caster(9_842)
      :ok = StatusStorage.apply_status(:player, 9_842, :sc_trickdead)

      assert Targeting.validate_cast_completion(caster, completing(target_type: :self)) ==
               {:error, :caster_restricted}

      assert Targeting.validate_cast_completion(caster, completing(id: 143, name: :nv_trickdead)) ==
               :ok
    end

    test "a performer completes only a skill its performance allows" do
      caster = player_caster(9_843)
      :ok = StatusStorage.apply_status(:player, 9_843, :sc_dancing, val1: 317)

      assert Targeting.validate_cast_completion(caster, completing(target_type: :self)) ==
               {:error, :caster_restricted}

      assert Targeting.validate_cast_completion(caster, completing(id: 304, name: :bd_adaptation)) ==
               :ok
    end

    @tag game_mode: :pre_renewal
    test "classic Roki's Weil fails a completing cast unless it is the caster's item skill" do
      caster = player_caster(9_844)
      :ok = StatusStorage.apply_status(:player, 9_844, :sc_rokisweil)

      assert Targeting.validate_cast_completion(caster, completing(target_type: :self)) ==
               {:error, :caster_restricted}

      assert Targeting.validate_cast_completion(caster, completing(target_type: :self), true) ==
               :ok
    end

    test "a free caster completes any cast" do
      assert Targeting.validate_cast_completion(mob_caster(), damage_cast()) == :ok
    end
  end

  describe "validate_delivery/4" do
    alias Aesir.ZoneServer.Mmo.Skill.Definition
    alias Aesir.ZoneServer.Mmo.StatusStorage

    defp splash_skill(attrs \\ []) do
      [id: 5, name: :sm_bash, display_name: "Bash", max_level: 1, damage_splash: true]
      |> Keyword.merge(attrs)
      |> Definition.build!(__MODULE__)
    end

    defp hidden_player(id) do
      :ok =
        UnitRegistry.register_unit(
          :player,
          id,
          PlayerState,
          %PlayerState{character_id: id},
          self()
        )

      :ok = StatusStorage.apply_status(:player, id, :sc_hiding)
      build(:player_combatant, unit_id: id)
    end

    defp boss, do: build(:mob_combatant, unit_id: 9_831) |> Map.put(:class, :boss)

    test "a direct hit is never re-checked; a unit hit always is" do
      target = hidden_player(9_832)

      assert Targeting.validate_delivery(boss(), target, splash_skill(), :direct) == :ok

      assert Targeting.validate_delivery(
               %{boss() | class: :normal},
               target,
               splash_skill(),
               :unit
             ) ==
               {:error, :target_concealed}

      assert Targeting.validate_delivery(boss(), target, splash_skill(), :unit) == :ok
    end

    test "an animated splash re-checks every recipient but the primary, for Splash non-NPC skills" do
      target = hidden_player(9_833)
      caster = %{boss() | class: :normal}

      assert Targeting.validate_delivery(
               caster,
               target,
               splash_skill(),
               {:splash, {:player, 9_833}}
             ) ==
               :ok

      assert Targeting.validate_delivery(caster, target, splash_skill(), {:splash, nil}) ==
               {:error, :target_concealed}

      for skill <- [splash_skill(damage_splash: false), splash_skill(is_npc: true)] do
        assert Targeting.validate_delivery(caster, target, skill, {:splash, nil}) == :ok
      end
    end

    test "an area attack checks secondaries without a caster, so a boss does not see them" do
      target = hidden_player(9_834)

      assert Targeting.validate_delivery(boss(), target, splash_skill(), {:area, nil}) ==
               {:error, :target_concealed}

      assert Targeting.validate_delivery(
               boss(),
               target,
               splash_skill(),
               {:area, {:player, 9_834}}
             ) ==
               :ok
    end

    test "placement reaches a hidden unit only for a TargetHidden skill" do
      hidden_player(9_835)

      refute Targeting.placement_reaches?(splash_skill(), {:player, 9_835})
      assert Targeting.placement_reaches?(splash_skill(target_hidden: true), {:player, 9_835})
      assert Targeting.placement_reaches?(splash_skill(), {:player, 9_836})
    end
  end

  describe "attack_visible?/2" do
    alias Aesir.ZoneServer.Mmo.StatusStorage

    test "a normal attack sees through neither Hiding nor Cloaking without boss or detector" do
      :ok =
        UnitRegistry.register_unit(
          :player,
          9_820,
          PlayerState,
          %PlayerState{character_id: 9_820},
          self()
        )

      :ok = StatusStorage.apply_status(:player, 9_820, :sc_cloaking)
      target = %{unit_type: :player, unit_id: 9_820}

      refute Targeting.attack_visible?(%{class: :normal, detector: false}, target)
      assert Targeting.attack_visible?(%{class: :boss, detector: false}, target)
      assert Targeting.attack_visible?(%{class: :normal, detector: true}, target)
    end
  end

  describe "enemy?/2" do
    defp flora(owner_id, map_name) do
      build(:mob_state,
        instance_id: 9_100 + owner_id,
        owner_player_id: owner_id,
        summon_kind: :flora,
        map_name: map_name
      )
    end

    test "an ordinary monster's enemies are unchanged" do
      monster = build(:mob_state, instance_id: 9_001)
      player = build(:player_state)

      companion =
        build(:homunculus_state,
          world_gid: 500,
          owner_character_id: player.character_id,
          map_name: "prontera"
        )

      assert Targeting.enemy?(monster, player)
      assert Targeting.enemy?(monster, companion)
      refute Targeting.enemy?(monster, build(:mob_state, instance_id: 9_002))
    end

    @tag game_mode: :renewal
    test "on PvP ground a Flora is an enemy of a stranger and not of its owner's party member" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      owner = build(:player_state, party_id: 7, guild_id: 9)
      party_member = build(:player_state, party_id: 7)
      stranger = build(:player_state)
      :ok = UnitRegistry.register_player(owner, self())
      flora = flora(owner.character_id, "prontera")

      assert Targeting.enemy?(flora, stranger)
      assert Targeting.enemy?(stranger, flora)
      refute Targeting.enemy?(flora, party_member)
      refute Targeting.enemy?(party_member, flora)
    end

    test "a Flora is not an enemy of its owner's guild's guardian, outside or during the siege" do
      owner = build(:player_state, guild_id: 7)
      guildless = build(:player_state)
      :ok = UnitRegistry.register_player(owner, self())
      :ok = UnitRegistry.register_player(guildless, self())
      guardian = build(:mob_state, instance_id: 9_003, map_name: "aldeg_cas01", guild_id: 7)
      flora = flora(owner.character_id, "aldeg_cas01")
      stray = flora(guildless.character_id, "aldeg_cas01")

      refute Targeting.enemy?(flora, guardian)
      refute Targeting.enemy?(stray, guardian)

      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, true)

      refute Targeting.enemy?(flora, guardian)
      assert Targeting.enemy?(stray, guardian)
    end

    test "a guildless owner's Flora cannot target the Emperium on active siege ground" do
      :ok = MapFlags.set_runtime("prontera", :gvg, true)
      guildless = build(:player_state)
      guilded = build(:player_state, guild_id: 8)
      :ok = UnitRegistry.register_player(guildless, self())
      :ok = UnitRegistry.register_player(guilded, self())
      emperium = build(:mob_state, instance_id: 9_004, mob_id: 1288)

      refute Targeting.enemy?(flora(guildless.character_id, "prontera"), emperium)
      assert Targeting.enemy?(flora(guilded.character_id, "prontera"), emperium)
    end

    test "a Flora whose owner is not on the server counts the Emperium on active siege ground as an enemy" do
      :ok = MapFlags.set_runtime("prontera", :gvg, true)
      guildless = build(:player_state)
      absent = build(:player_state)
      :ok = UnitRegistry.register_player(guildless, self())
      emperium = build(:mob_state, instance_id: 9_005, mob_id: 1288)

      refute Targeting.enemy?(flora(guildless.character_id, "prontera"), emperium)
      assert Targeting.enemy?(flora(absent.character_id, "prontera"), emperium)
    end
  end

  describe "combat permissions in enemy validation" do
    setup {Mimic, :set_mimic_from_context}

    test "a :pvp-banned player is refused another player's summon" do
      :ok = Mimic.set_mimic_private()
      Mimic.stub(Mechanics, :mob_formulas, fn -> PreRenewal end)

      attacker = build(:player_state)
      owner = build(:player_state)
      :ok = UnitRegistry.register_player(attacker, self())
      :ok = UnitRegistry.register_player(owner, self())
      summon = flora(owner.character_id, "prontera")

      assert :ok = Targeting.validate_enemy_relation(attacker, summon)

      :ok = UnitRegistry.put_combat_flags(attacker.character_id, self(), MapSet.new([:pvp]))

      assert {:error, :invalid_target} = Targeting.validate_enemy_relation(attacker, summon)
    end

    test "an immune player's skill unit is refused as an enemy" do
      attacker = build(:player_state)
      placer = build(:player_state)
      :ok = UnitRegistry.register_player(placer, self())
      group = build(:skill_unit_group, caster_type: :player, caster_id: placer.character_id)
      :ok = Storage.insert(group)

      cell =
        build(:skill_unit_cell,
          group_id: group.group_id,
          map_name: "prontera",
          x: 1,
          y: 1,
          hp: 100
        )

      :ok = Storage.insert_cell(cell)
      trap = CombatTarget.to_combatant(cell)

      assert :ok = Targeting.validate_enemy_relation(attacker, trap)

      :ok = UnitRegistry.put_combat_flags(placer.character_id, self(), MapSet.new([:immune]))

      assert {:error, :invalid_target} = Targeting.validate_enemy_relation(attacker, trap)
    end
  end
end
