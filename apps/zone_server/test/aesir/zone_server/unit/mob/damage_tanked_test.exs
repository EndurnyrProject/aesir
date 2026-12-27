defmodule Aesir.ZoneServer.Unit.Mob.DamageTankedTest do
  @moduledoc """
  What a monster's own hits score as damage tanked for its MVP: driven from the
  swing or the skill hit, through the target's damage handler, back into the
  monster's session. The test process stands for every session.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CombatHandler, as: HomunculusCombatHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  @bash 5

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _ ->
      {:ok, %{damage: 120, is_critical: false}}
    end)

    stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
    stub(CharacterPersistence, :update_character, fn _, _, _ -> {:ok, %Character{}} end)

    %{boss: boss()}
  end

  test "a killing normal attack scores its whole damage, not the HP lost", %{boss: boss} do
    tank = player(101)
    id = tank.character_id

    assert :ok = AutoAttack.execute_mob_attack(boss, {:player, id})
    {hit, dead} = take_player_hit(tank)

    assert {120, _source, _metadata} = hit
    assert dead.game_state.action_state == :dead
    assert [{:player, ^id, 120}] = tanked(boss)

    # The corpse takes no further hit, so it tanks none.
    {damage, source, metadata} = hit
    {:noreply, _dead} = HealthHandler.apply_damage(damage, source, metadata, dead)
    refute_received {:"$gen_cast", {:combat, {:damage_tanked, _, _, _}}}
  end

  test "each normal attack adds to the tank's entry, and a dead monster scores no more",
       %{boss: boss} do
    tank = player(101, 1_000)
    id = tank.character_id

    swing = fn -> AutoAttack.execute_mob_attack(boss, {:player, id}) end
    assert :ok = swing.()
    {_hit, state} = take_player_hit(tank)
    assert :ok = swing.()
    take_player_hit(state.game_state)

    {scored, casts} = score(boss)
    assert length(casts) == 2

    assert [%{reward_owner_id: ^id, contributor_class: :normal, damage: 0, damage_tanked: 240}] =
             scored.contributions

    dead = MobState.set_dead(boss)
    assert {:noreply, ^dead} = MobSession.handle_cast(hd(casts), dead)
  end

  test "a Homunculus tanks for its owner, apart from the owner's own entry", %{boss: boss} do
    session = homunculus_session()
    gid = session.homunculus.world_gid
    owner_id = session.game_state.character_id

    assert :ok = AutoAttack.execute_mob_attack(boss, {:homunculus, gid})
    assert_received {:"$gen_cast", {:homunculus, {:apply_damage, ^gid, 120, _, _} = event}}
    assert {:noreply, hit} = HomunculusCombatHandler.handle(event, session)
    assert hit.homunculus.hp == 880

    assert {scored, [{:combat, {:damage_tanked, {:homunculus, ^gid}, ^owner_id, 120}}]} =
             score(boss)

    assert [%{reward_owner_id: ^owner_id, contributor_class: :homunculus, damage_tanked: 120}] =
             scored.contributions
  end

  test "a skill hit, a returned hit and a hit left with nothing are not tanked", %{boss: boss} do
    tank = player(101, 1_000)
    state = build(:session_state, game_state: tank)
    source = {:mob, boss.instance_id}

    for {damage, metadata} <- [
          {50, %{skill_id: @bash, skill_level: 1, dmg_type: :physical}},
          {50, %{reflected: true, div: 1}},
          {0, %{basic_attack?: true, dmg_type: :physical}}
        ],
        do: {:noreply, _state} = HealthHandler.apply_damage(damage, source, metadata, state)

    assert tanked(boss) == []
  end

  test "a player's normal attack on another player tanks nothing" do
    attacker = player(100, 1_000)
    tank = build(:session_state, game_state: player(101, 1_000))
    metadata = %{basic_attack?: true, dmg_type: :physical}

    {:noreply, _state} =
      HealthHandler.apply_damage(50, {:player, attacker.character_id}, metadata, tank)

    refute_received {:"$gen_cast", {:combat, {:damage_tanked, _, _, _}}}
  end

  describe "a hit on a player under Devotion" do
    setup do
      devotee = player(101, 1_000)
      crusader = player(103, 1_000)
      %{devotee: devotee, crusader: crusader}
    end

    test "normal: neither the Crusader nor the devotee tanks it", context do
      %{boss: boss, devotee: devotee, crusader: crusader} = context
      devote(devotee, crusader, 7)

      assert :ok = AutoAttack.execute_mob_attack(boss, {:player, devotee.character_id})
      assert {{120, _, %{redirected: true}}, _state} = take_player_hit(crusader)
      assert {{0, _, %{devotion_rerouted?: true}}, _state} = take_player_hit(devotee)

      assert tanked(boss) == []
    end

    test "skill: the Crusader tanks it, even one that dealt nothing", context do
      %{boss: boss, devotee: devotee, crusader: crusader} = context
      devote(devotee, crusader, 7)
      id = crusader.character_id

      for damage <- [80, 0] do
        assert {0, _hit} = prepare_skill_hit(boss, devotee, damage, false)
        assert {{^damage, _, _}, _state} = take_player_hit(crusader)
        assert [{:player, ^id, ^damage}] = tanked(boss)
      end
    end

    test "skill, out of the link's range: the devotee tanks only an instant one", context do
      %{boss: boss, devotee: devotee, crusader: crusader} = context
      id = devotee.character_id
      state = build(:session_state, game_state: devotee)
      source = {:mob, boss.instance_id}

      for {immediate?, expected} <- [{true, [{:player, id, 80}]}, {false, []}] do
        devote(devotee, crusader, 1)
        assert {80, hit} = prepare_skill_hit(boss, devotee, 80, immediate?)
        {:noreply, _state} = HealthHandler.apply_damage(80, source, hit, state)
        assert tanked(boss) == expected
      end
    end
  end

  defp prepare_skill_hit(boss, devotee, damage, immediate?) do
    hit = %{
      skill_id: @bash,
      skill_level: 1,
      dmg_type: :misc,
      proc: %{immediate?: immediate?}
    }

    DamageApplication.prepare_unit_damage(
      :player,
      devotee.character_id,
      damage,
      hit,
      {:mob, boss.instance_id}
    )
  end

  # Runs the oldest delivered player hit through `player`'s damage handler.
  defp take_player_hit(player) do
    assert_received {:"$gen_cast", {:unit, {:apply_damage, damage, source, metadata}}}
    state = build(:session_state, game_state: player)
    {:noreply, state} = HealthHandler.apply_damage(damage, source, metadata, state)
    {{damage, source, metadata}, state}
  end

  defp tanked(boss) do
    {_scored, casts} = score(boss)

    Enum.map(casts, fn {:combat, {:damage_tanked, {type, _gid}, id, damage}} ->
      {type, id, damage}
    end)
  end

  defp score(boss, casts \\ []) do
    receive do
      {:"$gen_cast", {:combat, {:damage_tanked, _, _, _}} = cast} ->
        {:noreply, boss} = MobSession.handle_cast(cast, boss)
        score(boss, casts ++ [cast])
    after
      0 -> {boss, casts}
    end
  end

  defp boss do
    definition = %{TestMob.definition(hp: 10_000) | mvp_exp: 1_000}

    mob =
      build(:mob_state, instance_id: System.unique_integer([:positive]), mob_data: definition)
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp player(x, hp \\ 100) do
    player =
      build(:player_state,
        x: x,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{},
          current_state: %{hp: hp, sp: 100},
          derived_stats: %{aspd: 170, max_hp: hp, max_sp: 100},
          progression: %{job_id: 0, base_level: 1, job_level: 1}
        }
      )

    id = player.character_id
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)
    player
  end

  defp homunculus_session do
    owner = player(99)

    homunculus =
      build(:homunculus_state,
        world_gid: System.unique_integer([:positive]),
        owner_character_id: owner.character_id,
        owner_session_pid: self(),
        lifecycle: :active,
        hp: 1_000,
        max_hp: 1_000,
        map_name: "prontera",
        x: 101,
        y: 100
      )

    gid = homunculus.world_gid
    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
    :ok = SpatialIndex.add_unit(:homunculus, gid, homunculus.x, homunculus.y, "prontera")

    build(:session_state,
      game_state: owner,
      homunculus: homunculus,
      homunculus_runtime: %Runtime{private_dirty: false}
    )
  end

  defp devote(devotee, crusader, range) do
    link = make_ref()
    devotee_id = devotee.character_id
    crusader_id = crusader.character_id

    :ok =
      StatusStorage.apply_status(:player, devotee_id, :sc_devotion,
        state: %{peer: {:player, crusader_id}, link_id: link, range: range}
      )

    :ok =
      StatusStorage.apply_status(:player, crusader_id, :sc_devoted_by,
        state: %{links: %{devotee_id => %{peer: {:player, devotee_id}, link_id: link}}}
      )
  end
end
