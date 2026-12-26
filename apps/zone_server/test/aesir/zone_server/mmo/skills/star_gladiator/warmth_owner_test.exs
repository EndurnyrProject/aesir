defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.WarmthOwnerTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Warmth
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarmthHandler
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> :ok end)

    player =
      build(:player_state,
        map_name: "prontera",
        x: 100,
        y: 100,
        stats: %{
          progression: %{base_level: 80, job_level: 50, job_id: 4047, learned_skills: %{}},
          combat_stats: %CombatStats{},
          current_state: %{hp: 100, sp: 10}
        }
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_player(player, self())

    :ok =
      StatusStorage.apply_status(:player, player.character_id, :sc_warm,
        val4: 801,
        duration: 60_000
      )

    Storage.insert(%Group{
      group_id: 801,
      skill_id: 428,
      skill_name: :sg_sun_warm,
      level: 1,
      caster_id: player.character_id,
      caster_type: :player,
      map_name: "prontera",
      center: {100, 100},
      cells: [{100, 100}]
    })

    {:ok, state: build(:session_state, game_state: player)}
  end

  test "target_disappears_mid_pass: advance once and ignore the stale reply", %{state: state} do
    first = target(901)
    second = target(902)
    waiting = WarmthHandler.pass(state, 801, 1000, [first, second])
    assert sp(waiting) == 8
    token = waiting.warmth.token
    next = WarmthHandler.settled(waiting, token, :gone)
    assert sp(next) == 6
    assert next.warmth.target.ref == {:mob, 902}
    assert WarmthHandler.settled(next, token, :gone) == next
    Storage.delete(801)
    done = WarmthHandler.settled(next, next.warmth.token, {:alive, {101, 100}})
    assert sp(done) == 6
    refute done.warmth
  end

  test "a stale selection costs nothing and a settled push ends this target", %{state: state} do
    target = target(903)
    stale = %{target | stamp: {"prontera", 12}}
    assert WarmthHandler.pass(state, 801, 1000, [stale]) == state
    waiting = WarmthHandler.pass(state, 801, 1000, [target])
    assert sp(waiting) == 8
    done = WarmthHandler.settled(waiting, waiting.warmth.token, {:alive, {103, 100}})
    refute done.warmth
    assert sp(done) == 8
  end

  test "a resisted push allows the next fee only after the owner responds", %{state: state} do
    waiting = WarmthHandler.pass(state, 801, 1000, [target(904)])

    done =
      Enum.reduce(1..5, waiting, fn n, waiting ->
        assert sp(waiting) == 10 - 2 * n
        assert_received {:"$gen_cast", {:movement, {:blow, {"prontera", 0}, _, _, opts}}}
        assert {Warmth, payload} = opts[:observer]
        {:ok, {_, mob, _}} = UnitRegistry.get_unit(:mob, 904)
        Warmth.deferred(payload, mob)
        assert_received {:warmth_settled, token, outcome}
        WarmthHandler.settled(waiting, token, outcome)
      end)

    refute done.warmth
    assert sp(done) == 0
  end

  defp target(id) do
    mob = build(:mob_state, instance_id: id, map_name: "prontera", x: 101, y: 100, hp: 1000)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    Warmth.select({:mob, id}, mob, self())
  end

  defp sp(state), do: state.game_state.stats.current_state.sp
end
