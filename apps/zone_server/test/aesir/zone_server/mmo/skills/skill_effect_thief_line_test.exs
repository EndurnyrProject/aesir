defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectThiefLineTest do
  @moduledoc """
  The Thief line's no-damage effect: the unleveled toggles, a refused endow,
  the stolen amount and the Divest family's shared result.
  """
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsCloaking
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsEnchantpoison
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsSplasher
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.RgRaid
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.RgStealcoin
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.RgStriparmor
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.StripCommon
  alias Aesir.ZoneServer.Mmo.Skills.Stalker.StChasewalk
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfHiding
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfSteal
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster_id 1_000
  @target_id 2_000

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:effect, packet})
      :ok
    end)

    stub(Broadcast, :to_player, fn id, packet ->
      send(test_pid, {:to_player, id, packet})
      :ok
    end)

    :ok
  end

  test "Hiding shows unleveled when it starts and when it ends" do
    caster = player()

    expect(StatusInterpreter, :toggle_status, fn :player, @caster_id, :sc_hiding, _ ->
      {:ok, :applied}
    end)

    expect(StatusInterpreter, :toggle_status, fn :player, @caster_id, :sc_hiding, _ ->
      {:ok, :removed}
    end)

    assert {:ok, ^caster} = TfHiding.cast(caster, :self, 3, definition(51))
    assert {:ok, ^caster} = TfHiding.cast(caster, :self, 3, definition(51))

    for _send <- 1..2 do
      assert_received {:effect,
                       %SkillEffect{
                         skill_id: 51,
                         level_display: :SKILL_LEVEL_DISPLAY_UNLEVELED,
                         src_id: @caster_id,
                         target_id: @caster_id,
                         result: 1
                       }}
    end
  end

  test "Chase Walk that fails to start shows result 0 and reports nothing" do
    caster = player()

    expect(StatusInterpreter, :toggle_status, fn :player, @caster_id, :sc_chasewalk, _ ->
      {:error, :prevented}
    end)

    assert {:ok, ^caster} = StChasewalk.cast(caster, :self, 2, definition(389))

    assert_received {:effect,
                     %SkillEffect{
                       skill_id: 389,
                       level_display: :SKILL_LEVEL_DISPLAY_UNLEVELED,
                       result: 0
                     }}

    refute_received {:to_player, _id, %SkillCastFailed{}}
  end

  test "a monster's second Chase Walk ends it and shows the end" do
    caster = mob()
    reject(&StatusInterpreter.apply_status/4)

    expect(StatusInterpreter, :toggle_status, fn :mob, @target_id, :sc_chasewalk, _ ->
      {:ok, :applied}
    end)

    expect(StatusInterpreter, :toggle_status, fn :mob, @target_id, :sc_chasewalk, _ ->
      {:ok, :removed}
    end)

    assert :ok = StChasewalk.mob_cast(caster, :self, 2, definition(389), %{})
    assert :ok = StChasewalk.mob_cast(caster, :self, 2, definition(389), %{})

    for _send <- 1..2 do
      assert_received {:effect,
                       %SkillEffect{
                         skill_id: 389,
                         level_display: :SKILL_LEVEL_DISPLAY_UNLEVELED,
                         src_id: @target_id,
                         result: 1
                       }}
    end
  end

  test "a monster's second Cloaking ends it and shows the end" do
    caster = mob()
    reject(&StatusInterpreter.apply_status/4)

    expect(StatusInterpreter, :toggle_status, fn :mob, @target_id, :sc_cloaking, _ ->
      {:ok, :applied}
    end)

    expect(StatusInterpreter, :toggle_status, fn :mob, @target_id, :sc_cloaking, _ ->
      {:ok, :removed}
    end)

    assert :ok = AsCloaking.mob_cast(caster, :self, 3, definition(135), %{})
    assert :ok = AsCloaking.mob_cast(caster, :self, 3, definition(135), %{})

    for _send <- 1..2 do
      assert_received {:effect,
                       %SkillEffect{
                         skill_id: 135,
                         level_display: :SKILL_LEVEL_DISPLAY_UNLEVELED,
                         src_id: @target_id,
                         result: 1
                       }}
    end
  end

  test "Venom Splasher arms a homunculus and shows the start" do
    homunculus =
      Aesir.ZoneServer.Factory.build(:homunculus_state,
        id: 77,
        lifecycle: :active,
        hp: 50,
        max_hp: 100
      )

    stub(TargetResolver, :resolve, fn {:homunculus, 77} ->
      {:ok, self(), homunculus, :homunculus}
    end)

    stub(UnitRegistry, :get_unit_info, fn :homunculus, 77 -> {:error, :not_found} end)
    expect(StatusInterpreter, :apply_status, fn :homunculus, 77, :sc_splasher, _ -> :ok end)

    assert {:ok, _caster} =
             AsSplasher.cast(player(), {:unit, {:homunculus, 77}}, 3, definition(141))

    assert_received {:effect, %SkillEffect{skill_id: 141, level: 3, target_id: 77, result: 1}}
  end

  test "Raid ends Hiding after its strikes" do
    test_pid = self()

    stub(SplashTargets, :select, fn _map, _center, _radius, _caster, _flag, _opts ->
      [{:mob, 1}]
    end)

    stub(Combat, :execute_skill_attack, fn _caster, {:mob, 1}, _opts ->
      send(test_pid, {:raid_step, :strike})
      :ok
    end)

    stub(StatusInterpreter, :remove_status, fn :mob, @target_id, :sc_hiding ->
      send(test_pid, {:raid_step, :hiding_ended})
      :ok
    end)

    assert {:ok, _caster} = RgRaid.cast(mob(), :self, 1, definition(214))

    assert_received {:raid_step, first}
    assert_received {:raid_step, second}
    assert [first, second] == [:strike, :hiding_ended]
  end

  test "Cloaking that fails to start reports a failure and shows nothing" do
    stub(MapCache, :adjacent_impassable?, fn _map, _x, _y -> true end)

    expect(StatusInterpreter, :toggle_status, fn :player, @caster_id, :sc_cloaking, _ ->
      {:error, :prevented}
    end)

    assert {:failed, _caster, reason} = AsCloaking.cast(player(), :self, 3, definition(135))
    refute_received {:effect, _packet}

    SkillHandler.report_cast_failure(135, @caster_id, reason)

    assert_received {:to_player, @caster_id,
                     %SkillCastFailed{
                       skill_id: 135,
                       reason: :SKILL_CAST_FAILURE_REASON_UNSPECIFIED
                     }}
  end

  test "Cloaking that starts shows unleveled" do
    stub(MapCache, :adjacent_impassable?, fn _map, _x, _y -> true end)

    expect(StatusInterpreter, :toggle_status, fn :player, @caster_id, :sc_cloaking, _ ->
      {:ok, :applied}
    end)

    assert {:ok, _caster} = AsCloaking.cast(player(), :self, 3, definition(135))

    assert_received {:effect,
                     %SkillEffect{
                       skill_id: 135,
                       level_display: :SKILL_LEVEL_DISPLAY_UNLEVELED,
                       src_id: @caster_id,
                       result: 1
                     }}
  end

  test "Enchant Poison refused shows result 0" do
    expect(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_encpoison, _ ->
      {:error, :prevented}
    end)

    assert {:failed, _caster, reason} =
             AsEnchantpoison.cast(player(), :self, 2, definition(138))

    SkillHandler.report_cast_failure(138, @caster_id, reason)

    assert_received {:to_player, @caster_id,
                     %SkillCastFailed{
                       skill_id: 138,
                       reason: :SKILL_CAST_FAILURE_REASON_UNSPECIFIED
                     }}

    assert_received {:effect,
                     %SkillEffect{
                       skill_id: 138,
                       level: 2,
                       level_display: :SKILL_LEVEL_DISPLAY_LEVEL,
                       src_id: @caster_id,
                       target_id: @caster_id,
                       result: 0
                     }}
  end

  test "Steal Coin shows the stolen amount" do
    caster = %{
      player()
      | zeny: 1_000,
        stats: %Stats{progression: %PlayerProgression{base_level: 50}}
    }

    stub(Stats, :get_effective_stat, fn _stats, _stat -> 0 end)
    stub(UnitRegistry, :get_unit, fn :mob, @target_id -> {:ok, {MobSession, mob(), self()}} end)
    expect(MobSession, :attempt_mug, fn _pid, _numbers, 4 -> {:ok, 345} end)
    stub(Combat, :execute_zero_damage_hit, fn mugged, @target_id, _flag -> mugged end)

    assert {:ok, %PlayerState{zeny: 1_345}} =
             RgStealcoin.cast(caster, {:unit, @target_id}, 4, definition(211))

    assert_received {:effect,
                     %SkillEffect{
                       skill_id: 211,
                       level: 345,
                       src_id: @caster_id,
                       target_id: @target_id,
                       result: 1
                     }}
  end

  test "Steal that takes nothing reports the plain skill failure and shows nothing" do
    caster = %{player() | stats: %Stats{}}
    stub(Stats, :get_effective_stat, fn _stats, _stat -> 0 end)
    stub(Stats, :get_equipment_modifier, fn _stats, _key -> 0 end)
    stub(UnitRegistry, :get_unit, fn :mob, @target_id -> {:ok, {MobSession, mob(), self()}} end)
    expect(MobSession, :attempt_steal, fn _pid, _numbers, 1 -> {:error, :miss} end)

    assert {:failed, ^caster, :skill_failed} =
             TfSteal.cast(caster, {:unit, {:mob, @target_id}}, 1, definition(50))

    refute_received {:effect, _packet}
  end

  test "a Divest that strips nothing shows result 0 and reports the plain failure" do
    caster = player()
    target = mob()
    stub(TargetResolver, :resolve, fn {:mob, @target_id} -> {:ok, self(), target, :mob} end)
    stub(StripCommon, :roll_success?, fn _rate -> false end)
    stub(PlayerState, :get_stats, fn _caster -> %{dex: 70} end)
    stub(MobState, :get_stats, fn _target -> %{dex: 20} end)

    assert {:ok, ^caster} =
             RgStriparmor.cast(caster, {:unit, {:mob, @target_id}}, 2, definition(217))

    assert_received {:effect,
                     %SkillEffect{
                       skill_id: 217,
                       level: 2,
                       src_id: @caster_id,
                       target_id: @target_id,
                       result: 0
                     }}

    assert_received {:to_player, @caster_id,
                     %SkillCastFailed{
                       skill_id: 217,
                       reason: :SKILL_CAST_FAILURE_REASON_UNSPECIFIED
                     }}
  end

  defp definition(id) do
    {:ok, definition} = Catalog.by_id(id)
    definition
  end

  defp player,
    do: %PlayerState{character_id: @caster_id, map_name: "prontera", x: 10, y: 10}

  defp mob do
    %MobState{
      instance_id: @target_id,
      mob_id: 1_002,
      mob_data: Aesir.TestMob.definition(),
      spawn_ref: nil,
      map_name: "prontera",
      x: 12,
      y: 10,
      hp: 100,
      sp: 100,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 100)
  end
end
