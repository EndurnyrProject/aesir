defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectAcolyteLineTest do
  use ExUnit.Case, async: true
  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.SkillHeal
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlCure
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHeal
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlTeleport
  alias Aesir.ZoneServer.Mmo.Skills.HighPriest.HpAssumptio
  alias Aesir.ZoneServer.Mmo.Skills.HighPriest.HpBasilica
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrAspersio
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrKyrie
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrLexaeterna
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrStrecovery
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @caster_id 1_000
  @ally_id 2_000
  @mob_id 3_000
  @homunculus_id 4_000
  @homunculus_record_id 41

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(TargetResolver, :resolve_target_position, fn _target ->
      {:ok, :player, {160, 155, "prontera"}}
    end)

    {:ok, caster: build(:player_state, character_id: @caster_id)}
  end

  defp definition(id) do
    {:ok, definition} = Catalog.by_id(id)
    definition
  end

  defp living_ally(caster) do
    stub(Combat, :resolve_combatant, fn _ ->
      {:ok, PlayerState.to_combatant(%{caster | character_id: @ally_id})}
    end)
  end

  defp monster do
    stub(Combat, :resolve_combatant, fn _ ->
      {:ok, MobState.to_combatant(build(:mob_state, instance_id: @mob_id))}
    end)
  end

  describe "Heal" do
    setup %{caster: caster} do
      living_ally(caster)
      stub(SkillHeal, :caster, fn _caster -> :heal_caster end)
      stub(SkillHeal, :amount, fn _caster, _target, 28, 5, true -> 350 end)
      stub(Combat, :apply_heal, fn _type, _id, _amount, _source -> :ok end)
      :ok
    end

    test "Heal shows the healed amount", %{caster: caster} do
      assert {:ok, _caster} = AlHeal.cast(caster, {:unit, @ally_id}, 5, definition(28))

      assert_received {:packet,
                       %SkillEffect{
                         skill_id: 28,
                         level: 350,
                         src_id: @caster_id,
                         target_id: @ally_id,
                         result: 1
                       }}
    end

    test "a zeroed heal still shows, with number 0, in Frenzy and on an immune target",
         %{caster: caster} do
      stub(StatusStorage, :has_status?, fn _type, _id, status -> status == :sc_berserk end)
      AlHeal.cast(caster, {:unit, @ally_id}, 5, definition(28))
      assert_received {:packet, %SkillEffect{skill_id: 28, level: 0, result: 1}}

      stub(StatusStorage, :has_status?, fn _type, _id, _status -> false end)
      stub(MagicDefense, :immune?, fn _ref -> true end)
      AlHeal.cast(caster, {:unit, @ally_id}, 5, definition(28))
      assert_received {:packet, %SkillEffect{skill_id: 28, level: 0, result: 1}}
    end
  end

  describe "an immune target" do
    setup do
      stub(MagicDefense, :immune?, fn _ref -> true end)
      reject(&StatusInterpreter.remove_status/3)
      :ok
    end

    test "Cure on an immune target cures nothing and shows result 0", %{caster: caster} do
      assert {:ok, _caster} = AlCure.cast(caster, {:unit, {:player, @ally_id}}, 1, definition(35))

      assert_received {:packet,
                       %SkillEffect{skill_id: 35, level: 1, target_id: @ally_id, result: 0}}
    end

    test "Status Recovery on an immune target cures nothing and shows result 0",
         %{caster: caster} do
      assert {:ok, _caster} =
               PrStrecovery.cast(caster, {:unit, {:player, @ally_id}}, 1, definition(72))

      assert_received {:packet,
                       %SkillEffect{skill_id: 72, level: 1, target_id: @ally_id, result: 0}}
    end
  end

  test "Aspersio by a player on a monster shows result 0 and starts nothing", %{caster: caster} do
    monster()
    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, _caster} = PrAspersio.cast(caster, {:unit, @mob_id}, 5, definition(68))

    assert_received {:packet,
                     %SkillEffect{skill_id: 68, src_id: @caster_id, target_id: @mob_id, result: 0}}
  end

  test "Aspersio on a typed ally reference starts and shows on the ally's id", %{caster: caster} do
    living_ally(caster)

    expect(StatusInterpreter, :apply_status, fn :player, @ally_id, :sc_aspersio, _params ->
      :ok
    end)

    assert {:ok, _caster} =
             PrAspersio.cast(caster, {:unit, {:player, @ally_id}}, 5, definition(68))

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 68,
                       src_id: @caster_id,
                       target_id: @ally_id,
                       result: 1
                     }}
  end

  test "Kyrie Eleison shows from its target with the start result", %{caster: caster} do
    :ok = UnitRegistry.register_player(%{caster | character_id: @ally_id}, self())
    stub(StatusInterpreter, :apply_status, fn :player, @ally_id, :sc_kyrie, _params -> :ok end)

    assert {:ok, _caster} = PrKyrie.cast(caster, {:unit, @ally_id}, 10, definition(73))

    assert_received {:packet,
                     %SkillEffect{skill_id: 73, src_id: @ally_id, target_id: @ally_id, result: 1}}
  end

  test "Kyrie Eleison on a typed player reference shields the player and shows from it",
       %{caster: caster} do
    target =
      PlayerStateFixture.build(%{
        character_id: @ally_id,
        stats: %{derived_stats: %{max_hp: 2_001}}
      })

    :ok = UnitRegistry.register_player(target, self())

    expect(StatusInterpreter, :apply_status, fn :player, @ally_id, :sc_kyrie, params ->
      assert params[:val2] == 600
      assert params[:val3] == 10
      :ok
    end)

    assert {:ok, _caster} =
             PrKyrie.cast(caster, {:unit, {:player, @ally_id}}, 10, definition(73))

    assert_received {:packet,
                     %SkillEffect{skill_id: 73, src_id: @ally_id, target_id: @ally_id, result: 1}}
  end

  test "Kyrie Eleison on a homunculus shields its world unit and shows from it",
       %{caster: caster} do
    homunculus =
      build(:homunculus_state,
        id: @homunculus_record_id,
        world_gid: @homunculus_id,
        owner_session_pid: self(),
        lifecycle: :active,
        map_name: "prontera",
        x: 160,
        y: 155,
        hp: 1_000,
        max_hp: 1_000
      )

    :ok =
      UnitRegistry.register_unit(:homunculus, @homunculus_id, HomunculusState, homunculus, self())

    assert {:ok, _caster} =
             PrKyrie.cast(caster, {:unit, {:homunculus, @homunculus_id}}, 10, definition(73))

    assert %{state: %{shield_hp: 300, hits_remaining: 10}} =
             StatusStorage.get_status(:homunculus, @homunculus_id, :sc_kyrie)

    refute StatusStorage.has_status?(:homunculus, @homunculus_record_id, :sc_kyrie)

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 73,
                       src_id: @homunculus_id,
                       target_id: @homunculus_id,
                       result: 1
                     }}
  end

  test "Kyrie Eleison on a monster starts no barrier and shows result 0 from the monster",
       %{caster: caster} do
    mob = build(:mob_state, instance_id: @mob_id)
    stub(TargetResolver, :resolve, fn @mob_id -> {:ok, self(), mob, :mob} end)
    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, _caster} = PrKyrie.cast(caster, {:unit, @mob_id}, 10, definition(73))

    assert_received {:packet,
                     %SkillEffect{skill_id: 73, src_id: @mob_id, target_id: @mob_id, result: 0}}
  end

  test "a refused status start shows result 0", %{caster: caster} do
    target =
      PlayerStateFixture.build(%{character_id: @ally_id, stats: %{combat_stats: %CombatStats{}}})

    :ok = UnitRegistry.register_player(target, self())
    :ok = StatusStorage.apply_status(:player, @ally_id, :sc_freeze, duration: 60_000)

    assert {:ok, _caster} = PrLexaeterna.cast(caster, {:unit, @ally_id}, 1, definition(78))

    refute StatusStorage.has_status?(:player, @ally_id, :sc_aeterna)

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 78,
                       src_id: @caster_id,
                       target_id: @ally_id,
                       result: 0
                     }}
  end

  test "Teleport at the wing's level warps to the save point and shows nothing", %{
    caster: caster
  } do
    caster = %{caster | save_map: "prontera", save_x: 150, save_y: 190}

    assert {:ok, %{pending_warp: {"prontera", 150, 190}}} =
             AlTeleport.cast_with_origin(caster, :self, 3, definition(26), :item)

    refute_received {:packet, %SkillEffect{}}
  end

  test "Teleport shows its effect at the caster's starting cell, then stages the warp", %{
    caster: caster
  } do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn map_name, x, y, _range, packet ->
      send(test_pid, {:packet_at, map_name, x, y, packet})
      :ok
    end)

    stub(Cell, :random_traversable, fn "prontera" -> {:ok, {42, 77}} end)
    caster = %{caster | map_name: "prontera", x: 150, y: 150}

    assert {:ok, %{pending_warp: {"prontera", 42, 77}}} =
             AlTeleport.cast(caster, :self, 1, definition(26))

    assert_received {:packet_at, "prontera", 150, 150,
                     %SkillEffect{
                       skill_id: 26,
                       level: 1,
                       src_id: @caster_id,
                       target_id: @caster_id,
                       result: 1
                     }}
  end

  test "Assumptio by a player on a monster reports a failure and shows nothing",
       %{caster: caster} do
    monster()
    reject(&StatusInterpreter.apply_status/4)

    assert {:failed, _caster, :invalid_target} =
             HpAssumptio.cast(caster, {:unit, @mob_id}, 5, definition(361))

    refute_received {:packet, %SkillEffect{}}
  end

  @tag game_mode: :renewal
  test "Basilica shows a refused start with result 0 and still completes the cast", %{
    caster: caster
  } do
    stub(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_basilica_buff, _params ->
      {:error, :prevented}
    end)

    assert {:ok, _caster} = HpBasilica.cast(caster, :self, 1, definition(362))

    assert_received {:packet, %SkillEffect{skill_id: 362, src_id: @caster_id, result: 0}}
  end
end
