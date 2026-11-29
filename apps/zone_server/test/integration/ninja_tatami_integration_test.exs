defmodule Aesir.ZoneServer.Integration.NinjaTatamiIntegrationTest do
  @moduledoc """
  Exercises Improvised Defense through the real cast, SP settlement, unit pass,
  strike and movement. The skill-unit manager runs without its own cadence, so
  each test decides when the first pass strikes.
  """

  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Commons.GameMode
  alias Aesir.Net.MoveRequest
  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession

  @moduletag :capture_log

  @ninja 25
  @tatami 527
  @mob_hp 50_000
  @isolated_map "1@cor"
  @isolated_cell {151, 142}

  setup :set_mimic_from_context

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)

    stop_supervised!({:integration_default, Manager})

    manager =
      start_supervised!(%{
        id: :tatami_manager,
        start:
          {Manager, :start_link,
           [[name: nil, schedule_tick: fn _pid, _interval -> make_ref() end]]}
      })

    Process.put({Manager, :server}, manager)

    character = ninja()

    caster =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    %{caster: caster, id: character.id, manager: manager}
  end

  test "a struck mob is pushed once from the caster's current cell; a mob walking onto a passed cell is not struck",
       %{caster: caster, id: id, manager: manager} do
    struck = mob({152, 150})
    shielded = mob({148, 150})

    :ok =
      StatusInterpreter.apply_status(:mob, shielded.unit_id, :sc_kyrie, val2: 100_000, val3: 10)

    cast(caster, id, 5)
    assert_eventually(fn -> sp(caster) == 85 and tatami_group() != nil end)

    simulate_incoming_message(caster.pid, %MoveRequest{dest_x: 154, dest_y: 150})
    assert_eventually(fn -> player_position(caster) == {154, 150} end)

    assert :ok = Manager.tick(manager)

    blow = if GameMode.mode() == :renewal, do: 4, else: 3
    assert_eventually(fn -> position(struck) == {152 - blow, 150} end)
    assert get_mob_state(struck.pid).hp < @mob_hp

    assert %{state: %{shield_hp: shield_hp}} =
             StatusStorage.get_status(:mob, shielded.unit_id, :sc_kyrie)

    assert shield_hp < 100_000
    assert settled_position(shielded) == {148, 150}

    struck_hp = get_mob_state(struck.pid).hp
    walker = mob({150, 155})
    MobSession.move_to(walker.pid, 150, 152)
    assert_eventually(fn -> position(walker) == {150, 152} end)

    assert :ok = Manager.tick(manager)

    settled_position(walker)
    settled_position(struck)
    assert get_mob_state(walker.pid).hp == @mob_hp
    assert get_mob_state(struck.pid).hp == struck_hp
  end

  test "a monster's mats strike and push the player standing on them", %{
    caster: player,
    manager: manager
  } do
    max_hp = get_player_state(player.pid).stats.current_state.hp
    caster = start_mob_session(position: {147, 150}, max_hp: @mob_hp)

    assert :ok = Executor.execute(get_mob_state(caster.pid), tatami_row())
    assert %{caster_type: :mob} = tatami_group()

    assert :ok = Manager.tick(manager)

    blow = if GameMode.mode() == :renewal, do: 4, else: 3
    assert_eventually(fn -> player_position(player) == {150 + blow, 150} end)
    assert get_player_state(player.pid).stats.current_state.hp < max_hp
  end

  test "the holder loses Improvised Defense on its first step, before the status runs out",
       %{caster: caster, id: id} do
    cast_at = System.monotonic_time(:millisecond)
    cast(caster, id, 5)
    assert_eventually(fn -> StatusStorage.has_status?(:player, id, :sc_tatamigaeshi) end)

    simulate_incoming_message(caster.pid, %MoveRequest{dest_x: 151, dest_y: 150})
    assert_eventually(fn -> player_position(caster) == {151, 150} end)

    refute StatusStorage.has_status?(:player, id, :sc_tatamigaeshi)
    assert System.monotonic_time(:millisecond) < cast_at + 3_000
  end

  describe "a placement that keeps no cell" do
    test "Land Protector over every cell still spends 15 SP and starts no status", %{
      caster: caster,
      id: id
    } do
      protector = start_mob_session(position: {150, 150}, max_hp: @mob_hp)
      assert :ok = Executor.execute(get_mob_state(protector.pid), land_protector_row())

      cast(caster, id, 5)

      assert_eventually(fn -> sp(caster) == 85 end)
      refute StatusStorage.has_status?(:player, id, :sc_tatamigaeshi)
      assert tatami_group() == nil
    end

    test "a footprint with no standable cell still spends 15 SP and starts no status" do
      start_per_test_map(@isolated_map)
      character = ninja(@isolated_map, @isolated_cell)

      caster =
        start_player_session(
          character: character,
          map_name: @isolated_map,
          position: @isolated_cell
        )

      cast(caster, character.id, 1)

      assert_eventually(fn -> sp(caster) == 85 end)
      refute StatusStorage.has_status?(:player, character.id, :sc_tatamigaeshi)
      assert tatami_group() == nil
    end
  end

  defp ninja(map \\ "prontera", {x, y} \\ {150, 150}) do
    insert(:character,
      class: @ninja,
      base_level: 60,
      sp: 100,
      last_map: map,
      last_x: x,
      last_y: y,
      learned_skills: %{Integer.to_string(@tatami) => 5}
    )
  end

  defp mob(position),
    do: start_mob_session(position: position, max_hp: @mob_hp, vit: 0, luk: 0, agi: 0)

  defp position(mob) do
    state = get_mob_state(mob.pid)
    {state.x, state.y}
  end

  defp settled_position(mob) do
    get_mob_state(mob.pid)
    position(mob)
  end

  defp player_position(session) do
    state = get_player_state(session.pid)
    {state.x, state.y}
  end

  defp sp(session), do: get_player_state(session.pid).stats.current_state.sp

  defp tatami_group, do: Enum.find(Storage.all(), &(&1.skill_name == :nj_tatamigaeshi))

  defp tatami_row, do: %{skill: "NJ_TATAMIGAESHI", skill_id: @tatami, target: :self, level: 5}

  defp land_protector_row,
    do: %{skill: "SA_LANDPROTECTOR", skill_id: 288, target: :self, level: 5}

  defp cast(caster, id, level),
    do:
      simulate_incoming_message(caster.pid, %SkillCast{
        skill_id: @tatami,
        level: level,
        target_id: id
      })
end
