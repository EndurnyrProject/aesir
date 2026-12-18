defmodule Aesir.ZoneServer.Unit.Mob.AssistTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.Assist
  alias Aesir.ZoneServer.Unit.Mob.Handlers.AiHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  test "a miss spends the attacker's link interval even when nobody can answer" do
    expect(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)
    attacker = mob(501)
    swung = AIStateMachine.attack_once(attacker, player_target())

    assert is_integer(swung.last_attack_time)
    assert swung.last_linktime == swung.last_attack_time
  end

  test "an intercepted swing calls every visible pack mate in the 11-cell square before interception" do
    attacker = mob(501, target_ref: {:player, 99})
    target = player_target()
    mob(502, x: 89, y: 89)
    mob(503, x: 111, y: 111)
    mob(504, x: 112)
    mob(505, y: 103)
    mob(506, map_name: "geffen")
    stub(Cell, :blocks_projectiles?, fn "prontera", x, y -> {x, y} == {100, 101} end)

    expect(Interpreter, :before_weapon_hit, fn :player, 42, _ ->
      assert_received {:"$gen_cast", {:ai, {:assist, 1002, ^target, tick}}}
      assert_received {:"$gen_cast", {:ai, {:assist, 1002, ^target, ^tick}}}
      refute_received {:"$gen_cast", {:ai, {:assist, _, _, _}}}
      {:intercept, :caught}
    end)

    swung = AIStateMachine.attack_once(attacker, target)
    assert swung.last_linktime == swung.last_attack_time
    assert swung.target_ref == {:player, 99}
  end

  test "the continuous swing uses the shared one-second interval on both sides" do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)
    target = player_target()
    attacker = mob(501, target_ref: target, last_linktime: 9_000)
    mob(502, last_linktime: 9_000)
    mob(503, last_linktime: 9_001)

    early = AIStateMachine.process_ai(attacker, 9_999)
    assert early.last_attack_time == 9_999
    assert early.last_linktime == 9_000
    refute_received {:"$gen_cast", {:ai, {:assist, _, _, _}}}

    ready = AIStateMachine.process_ai(attacker, 10_000)
    assert ready.last_linktime == 10_000
    assert is_integer(ready.attack_timer_at) and ready.attack_timer_at > 10_000
    assert_received {:"$gen_cast", {:ai, {:assist, 1002, ^target, 10_000}}}
    refute_received {:"$gen_cast", {:ai, {:assist, _, _, _}}}
  end

  test "neither arming the timer nor failing final validation calls for help" do
    target = player_target()
    attacker = mob(501, target_ref: target, attack_delay_until: 10_000)
    mob(502)

    waiting = AIStateMachine.process_ai(attacker, 9_999)
    assert waiting.attack_timer_at == 10_000
    assert waiting.last_linktime == 0

    expect(AttackValidator, :validate_mob_attack, fn _, _ -> {:error, :projectile_blocked} end)
    refused = AIStateMachine.process_ai(attacker, 10_000)
    assert refused.last_linktime == 0
    assert refused.last_attack_time == nil
    refute_received {:"$gen_cast", {:ai, {:assist, _, _, _}}}
  end

  test "removing the attacker's calculated assist mode prevents linking, not the swing" do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)
    attacker = mob(501)
    mob(502)
    disabled = put_in(attacker.calculated.mode, MobMode.mask([:can_attack]))
    swung = AIStateMachine.attack_once(disabled, player_target())

    assert is_integer(swung.last_attack_time)
    assert swung.last_linktime == 0
    refute_received {:"$gen_cast", {:ai, {:assist, _, _, _}}}
  end

  test "a summoned monster calls for help against a monster, not its owner or its AI target" do
    {:player, owner_id} = player_target()
    attacker = mob(501, owner_player_id: owner_id, summon_kind: :flora)
    mob(502)
    mob(503, x: 101, species: 1003)
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)

    swung = AIStateMachine.attack_once(attacker, {:mob, 503})
    assert_received {:"$gen_cast", {:ai, {:assist, 1002, {:mob, 503}, tick}}}
    assert tick == swung.last_attack_time
  end

  test "the search skips the caller, other kinds, non-assist, busy, dead and out-of-range mobs" do
    stub(Config, :assist_range, fn -> 2 end)
    caller = mob(501)
    mob(502, species: 1003)
    mob(503, modes: [:can_attack])
    mob(504, target_ref: {:player, 77})
    mob(505, loot_target_id: 77)
    mob(506, is_dead: true)
    mob(507, x: 103)

    Assist.call(caller, {:player, 42}, 10_000)
    refute_received {:"$gen_cast", {:ai, {:assist, _, _, _}}}
  end

  for type <- [:player, :mob, :homunculus, :skill_unit] do
    test "an ally takes a #{type} target without checking attack permission or a path to it" do
      caller = mob(501)
      ally = mob(502, modes: [:assist], last_linktime: 9_000)
      target = {unquote(type), 42}

      Assist.call(caller, target, 10_000)
      assert_received {:"$gen_cast", {:ai, {:assist, 1002, ^target, 10_000}}}
      assert {:noreply, linked} = AiHandler.handle_assist(ally, 1002, target, 10_000)
      assert linked == %{ally | target_ref: target, last_linktime: 10_000}
      assert {:ok, {MobState, ^linked, _}} = UnitRegistry.get_unit(:mob, 502)
    end
  end

  test "a queued call cannot overwrite a new target or bypass a change in eligibility" do
    ally = mob(502)

    for changed <- [
          %{ally | target_ref: {:mob, 74}},
          %{ally | loot_target_id: 74},
          %{ally | last_linktime: 9_001},
          %{ally | mob_id: 1003},
          %{ally | is_dead: true},
          put_in(ally.calculated.mode, MobMode.mask([:can_attack]))
        ] do
      assert {:noreply, ^changed} = AiHandler.handle_assist(changed, 1002, {:player, 42}, 10_000)
    end
  end

  defp mob(id, opts \\ []) do
    {modes, opts} = Keyword.pop(opts, :modes, [:can_attack, :assist])
    {species, opts} = Keyword.pop(opts, :species, 1002)
    definition = TestMob.definition(id: species, modes: modes)
    state = build(:mob_state, [instance_id: id, mob_data: definition] ++ opts)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, state, self())
    :ok = SpatialIndex.add_unit(:mob, id, state.x, state.y, state.map_name)
    state
  end

  defp player_target do
    player =
      build(:player_state,
        character_id: 42,
        map_name: "prontera",
        x: 101,
        y: 100,
        stats: %{progression: %{base_level: 1, job_level: 1}}
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    {:player, player.character_id}
  end
end
