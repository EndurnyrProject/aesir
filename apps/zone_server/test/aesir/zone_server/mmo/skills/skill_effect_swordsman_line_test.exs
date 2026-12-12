defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectSwordsmanLineTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrAutoguard
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrReflectshield
  alias Aesir.ZoneServer.Mmo.Skills.Knight.KnTwohandquicken
  alias Aesir.ZoneServer.Mmo.Skills.LordKnight.LkTensionrelax
  alias Aesir.ZoneServer.Mmo.Skills.Novice.NvFirstaid
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmEndure
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmProvoke
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:effect, packet})
      :ok
    end)

    %{player: register_player(7_801, 99)}
  end

  defp register_player(id, base_level) do
    player =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Swordsman #{id}",
        class: 0,
        base_level: base_level,
        job_level: 1,
        str: 1,
        agi: 1,
        vit: 0,
        int: 1,
        dex: 1,
        luk: 0,
        hp: 40,
        sp: 11,
        last_map: "prontera",
        last_x: 100,
        last_y: 100
      })

    :ok = UnitRegistry.register_player(player, self())
    player
  end

  test "Two-Hand Quicken under Decrease AGI shows result 0", %{player: player} do
    id = player.character_id
    :ok = StatusStorage.apply_status(:player, id, :sc_decreaseagi)

    KnTwohandquicken.cast(player, :self, 1, KnTwohandquicken.definition())

    assert_received {:effect,
                     %SkillEffect{skill_id: 60, level: 1, src_id: ^id, target_id: ^id, result: 0}}
  end

  test "Two-Hand Quicken without it shows result 1", %{player: player} do
    id = player.character_id

    KnTwohandquicken.cast(player, :self, 1, KnTwohandquicken.definition())

    assert_received {:effect,
                     %SkillEffect{skill_id: 60, level: 1, src_id: ^id, target_id: ^id, result: 1}}
  end

  test "a toggle that is running shows the result of ending it", %{player: player} do
    id = player.character_id
    definition = CrAutoguard.definition()

    CrAutoguard.cast(player, :self, 3, definition)
    assert_received {:effect, %SkillEffect{skill_id: 249, level: 3, result: 1}}

    CrAutoguard.cast(player, :self, 3, definition)
    assert_received {:effect, %SkillEffect{skill_id: 249, level: 3, src_id: ^id, result: 1}}
    refute StatusStorage.has_status?(:player, id, :sc_autoguard)
  end

  test "First Aid shows the number 5", %{player: player} do
    id = player.character_id

    NvFirstaid.cast(player, :self, 1, NvFirstaid.definition())

    assert_received {:effect,
                     %SkillEffect{skill_id: 142, level: 5, src_id: ^id, target_id: ^id, result: 1}}
  end

  test "Provoke shows whether it took", %{player: player} do
    caster_id = player.character_id
    accepted = register_player(7_802, 1)
    accepted_id = accepted.character_id

    assert {:ok, ^player} =
             SmProvoke.cast(player, {:unit, {:player, accepted_id}}, 4, SmProvoke.definition())

    assert_received {:effect,
                     %SkillEffect{
                       skill_id: 6,
                       level: 4,
                       src_id: ^caster_id,
                       target_id: ^accepted_id,
                       result: 1
                     }}

    undead_id = register_player(7_803, 1).character_id
    {:ok, caster_info} = UnitRegistry.get_unit_info(:player, caster_id)
    {:ok, undead_info} = UnitRegistry.get_unit_info(:player, undead_id)

    stub(UnitRegistry, :get_unit_info, fn
      :player, ^undead_id -> {:ok, %{undead_info | element: :undead}}
      :player, ^caster_id -> {:ok, caster_info}
    end)

    assert {:ok, ^player} =
             SmProvoke.cast(player, {:unit, {:player, undead_id}}, 4, SmProvoke.definition())

    refute StatusStorage.has_status?(:player, undead_id, :sc_provoke)
    refute_received {:effect, %SkillEffect{skill_id: 6}}
  end

  test "a landed Provoke asks the player target's own session to cancel its cast" do
    caster = register_player(7_808, 99)
    target_id = register_player(7_809, 1).character_id

    assert {:ok, ^caster} =
             SmProvoke.cast(caster, {:unit, {:player, target_id}}, 4, SmProvoke.definition())

    assert_received {:"$gen_cast", {:skill, :interrupt_cancelable}}
  end

  test "a Provoke that loses its chance reports the failure to a player caster" do
    caster = register_player(7_804, 1)
    target_id = register_player(7_805, 99).character_id

    assert {:failed, ^caster, :resisted} =
             SmProvoke.cast(caster, {:unit, {:player, target_id}}, 1, SmProvoke.definition())

    refute StatusStorage.has_status?(:player, target_id, :sc_provoke)
    refute_received {:effect, %SkillEffect{skill_id: 6}}
    refute_received {:"$gen_cast", {:skill, :interrupt_cancelable}}
  end

  test "Provoke reads a homunculus target's level for its chance" do
    caster = register_player(7_806, 1)

    homunculus =
      build(:homunculus_state,
        lifecycle: :active,
        level: 99,
        hp: 100,
        max_hp: 100,
        world_gid: 7_807,
        map_name: "prontera",
        x: 101,
        y: 100
      )

    UnitRegistry.register_unit(:homunculus, 7_807, HomunculusState, homunculus, self())

    assert {:failed, ^caster, :resisted} =
             SmProvoke.cast(caster, {:unit, {:homunculus, 7_807}}, 1, SmProvoke.definition())

    refute StatusStorage.has_status?(:homunculus, 7_807, :sc_provoke)
    refute_received {:effect, %SkillEffect{skill_id: 6}}
  end

  test "Reflect Shield under Dark Crow fails without starting or showing", %{player: player} do
    id = player.character_id
    :ok = StatusStorage.apply_status(:player, id, :sc_darkcrow)

    assert {:failed, ^player, :skill_failed} =
             CrReflectshield.cast(player, :self, 3, CrReflectshield.definition())

    refute StatusStorage.has_status?(:player, id, :sc_reflectshield)
    refute_received {:effect, %SkillEffect{skill_id: 252}}
  end

  test "Tension Relax seats the player only when its status starts", %{player: player} do
    id = player.character_id

    stub(StatusInterpreter, :apply_status, fn :player, ^id, :sc_tensionrelax, _params ->
      {:error, :status_blocked}
    end)

    LkTensionrelax.cast(player, :self, 1, LkTensionrelax.definition())

    assert_received {:effect, %SkillEffect{skill_id: 358, level: 1, result: 0}}
    refute_received {:"$gen_cast", {:action, :sit}}
  end

  test "a monster casting Endure shows one effect with the monster as source" do
    mob = build(:mob_state, instance_id: 3_801)
    stub(StatusInterpreter, :apply_status, fn :mob, 3_801, :sc_endure, _params -> :ok end)

    SmEndure.cast(mob, :self, 2, SmEndure.definition())

    assert_received {:effect,
                     %SkillEffect{
                       skill_id: 8,
                       level: 2,
                       src_id: 3_801,
                       target_id: 3_801,
                       result: 1
                     }}

    refute_received {:effect, %SkillEffect{}}
  end
end
