defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjBunsinjyutsuTest do
  @moduledoc false
  use ExUnit.Case, async: true

  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.Castability
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjBunsinjyutsu
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @skill 532
  @orb 7524
  @ninja 5320

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    caster =
      build(:player_state,
        character_id: @ninja,
        zeny: 0,
        stats: %{
          combat_stats: %CombatStats{},
          progression: %{
            job_id: 25,
            base_level: 50,
            job_level: 10,
            learned_skills: %{@skill => 10}
          }
        },
        inventory: %{1 => %InventoryItem{nameid: @orb, amount: 2, identify: 1}}
      )

    stub(Broadcast, :to_in_range, fn
      map, x, y, _range, %SkillEffect{} = packet ->
        send(self(), {:skill_effect, {map, x, y}, packet})
        :ok

      _, _, _, _, _ ->
        :ok
    end)

    :ok = UnitRegistry.register_unit(:player, @ninja, PlayerState, caster, self())
    %{caster: caster}
  end

  test "without Nen the cast is refused before spending anything", %{caster: caster} do
    assert {:error, :skill_failed} = SkillInterpreter.begin_cast(caster, @skill, 1, :self)
    state = build(:session_state, game_state: caster)
    assert {:noreply, ^state} = SkillHandler.handle_use_skill(state, @skill, 1, @ninja)
    refute StatusStorage.has_status?(:player, @ninja, :sc_bunsinjyutsu)
  end

  test "a lower-level recast replaces the image and ends Nen before consuming the orb", %{
    caster: caster
  } do
    start_nen()

    :ok =
      StatusInterpreter.apply_status(:player, @ninja, :sc_bunsinjyutsu,
        val1: 10,
        duration: 240_000
      )

    stub(Inventory, :remove, fn inventory, index, amount ->
      assert %StatusEntry{val1: 3, val2: 2} =
               StatusStorage.get_status(:player, @ninja, :sc_bunsinjyutsu)

      refute StatusStorage.has_status?(:player, @ninja, :sc_nen)
      call_original(Inventory, :remove, [inventory, index, amount])
    end)

    assert {:casting, started, _info} = SkillInterpreter.begin_cast(caster, @skill, 3, :self)
    assert started.stats.current_state.sp == 100
    assert started.inventory[1].amount == 2

    assert {:local_effects, paid,
            [
              {:player,
               {:status_events,
                [sc_bunsinjyutsu: :removed, sc_bunsinjyutsu: :apply, sc_nen: :removed]}}
            ]} = SkillInterpreter.complete_cast(started, @skill, 3, :self)

    assert paid.stats.current_state.sp == 66
    assert paid.inventory[1].amount == 1

    assert %StatusEntry{val1: 3, val2: 2, started_at: start, expires_at: expiry} =
             StatusStorage.get_status(:player, @ninja, :sc_bunsinjyutsu)

    assert expiry - start == 100_000
    refute StatusStorage.has_status?(:player, @ninja, :sc_nen)

    assert_received {:skill_effect, _,
                     %SkillEffect{
                       skill_id: @skill,
                       level: 3,
                       src_id: @ninja,
                       target_id: @ninja,
                       result: 1
                     }}
  end

  test "the cast completes after Nen expires during the cast bar", %{caster: caster} do
    start_nen()
    assert {:casting, started, _info} = SkillInterpreter.begin_cast(caster, @skill, 1, :self)

    nen = StatusStorage.get_status(:player, @ninja, :sc_nen)
    assert StatusInterpreter.expire_status_if_current(:player, @ninja, :sc_nen, nen)

    assert {:local_effects, paid, [{:player, {:status_events, [sc_bunsinjyutsu: :apply]}}]} =
             SkillInterpreter.complete_cast(started, @skill, 1, :self)

    assert paid.stats.current_state.sp == 70
    assert paid.inventory[1].amount == 1
    assert %StatusEntry{val1: 1} = StatusStorage.get_status(:player, @ninja, :sc_bunsinjyutsu)
  end

  test "damage interrupts the cast without spending SP, the orb, or Nen", %{caster: caster} do
    start_nen()
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
    state = build(:session_state, game_state: caster)
    assert {:noreply, casting} = SkillHandler.handle_use_skill(state, @skill, 1, @ninja)
    assert %{token: token} = casting.game_state.casting

    assert {:noreply, interrupted} = HealthHandler.apply_damage(1, nil, casting)
    assert interrupted.game_state.casting == nil
    assert {:noreply, ^interrupted} = SkillHandler.handle_cast_complete(interrupted, token)
    assert interrupted.game_state.stats.current_state.sp == 100
    assert interrupted.game_state.inventory[1].amount == 2
    assert StatusStorage.has_status?(:player, @ninja, :sc_nen)
    refute StatusStorage.has_status?(:player, @ninja, :sc_bunsinjyutsu)
  end

  test "a refused status start still ends Nen and consumes both costs", %{caster: caster} do
    caster = %{caster | stats: Calculator.calculate_stats(caster.stats)}
    start_nen()

    stub(StatusInterpreter, :apply_status_with_events, fn
      :player, @ninja, :sc_bunsinjyutsu, _params -> {:error, :immune, []}
    end)

    stub(InventoryOps, :apply_change, fn @ninja, _old, new, _change -> {:ok, new} end)

    stub(CharacterPersistence, :update_character, fn @ninja, _attrs, _opts ->
      {:ok, %Character{}}
    end)

    state = build(:session_state, game_state: caster)
    assert {:noreply, casting} = SkillHandler.handle_use_skill(state, @skill, 10, @ninja)
    assert %{token: token} = casting.game_state.casting
    assert {:noreply, %{game_state: paid}} = SkillHandler.handle_cast_complete(casting, token)

    assert paid.stats.current_state.sp == 52
    assert paid.inventory[1].amount == 1
    refute StatusStorage.has_status?(:player, @ninja, :sc_nen)
    refute StatusStorage.has_status?(:player, @ninja, :sc_bunsinjyutsu)

    origin = {caster.map_name, caster.x, caster.y}

    assert_received {:skill_effect, ^origin,
                     %SkillEffect{
                       skill_id: @skill,
                       level: 10,
                       src_id: @ninja,
                       target_id: @ninja,
                       result: 0
                     }}

    refute_received {:skill_effect, _, %SkillEffect{skill_id: @skill}}
  end

  test "a level-11 monster cast needs no Nen, pays nothing, and extends the duration" do
    mob = build(:mob_state, instance_id: 5321)
    id = mob.instance_id
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    definition = NjBunsinjyutsu.definition()

    assert :ok = Castability.check(definition, :mob)
    assert {:ok, ^mob} = NjBunsinjyutsu.begin_attempt(mob, :self, 11, definition)
    assert {:ok, ^mob} = NjBunsinjyutsu.cast(mob, {:unit, id}, 11, definition)

    assert %StatusEntry{val1: 11, val2: 6, started_at: start, expires_at: expiry} =
             StatusStorage.get_status(:mob, id, :sc_bunsinjyutsu)

    assert expiry - start == 260_000

    origin = {mob.map_name, mob.x, mob.y}

    assert_received {:skill_effect, ^origin,
                     %SkillEffect{
                       skill_id: @skill,
                       level: 11,
                       src_id: ^id,
                       target_id: ^id,
                       result: 1
                     }}
  end

  defp start_nen do
    :ok = StatusInterpreter.apply_status(:player, @ninja, :sc_nen, val1: 1, duration: 30_000)
  end
end
