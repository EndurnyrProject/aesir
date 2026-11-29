defmodule Aesir.ZoneServer.Integration.NinjaKirikageIntegrationTest do
  @moduledoc "Exercises Shadow Slash from Hiding through the real cast, move, reveal and strike."

  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgSafetywall
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @moduletag :capture_log

  @ninja 25
  @shadow_jump 529
  @kirikage 530
  @mob_hp 50_000
  @mob_cell {157, 150}

  setup :set_mimic_from_context

  setup do
    character =
      insert(:character,
        class: @ninja,
        base_level: 60,
        sp: 100,
        learned_skills: %{
          Integer.to_string(@kirikage) => 5,
          Integer.to_string(@shadow_jump) => 5
        }
      )

    caster =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    mob = start_mob_session(position: @mob_cell, max_hp: @mob_hp, vit: 0, luk: 0)

    :ok = PlayerSession.apply_status(caster.pid, :sc_hiding, caster_id: character.id)
    assert_eventually(fn -> StatusStorage.has_status?(:player, character.id, :sc_hiding) end)

    %{caster: caster, id: character.id, mob: mob}
  end

  test "from Hiding the caster lands next to the target, visible, and strikes it as a short attack",
       %{caster: caster, id: id, mob: mob} do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    :ok = StatusStorage.apply_status(:mob, mob.unit_id, :sc_pneuma)

    cast_kirikage(caster, mob.unit_id)

    assert_eventually(fn -> get_mob_state(mob.pid).hp < @mob_hp end)
    assert_landed_revealed_and_paid(caster, id)
  end

  test "a miss still moves the caster, ends Hiding and keeps the cost",
       %{caster: caster, id: id, mob: mob} do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)

    cast_kirikage(caster, mob.unit_id)

    assert_eventually(fn -> not StatusStorage.has_status?(:player, id, :sc_hiding) end)
    assert_landed_revealed_and_paid(caster, id)
    assert get_mob_state(mob.pid).hp == @mob_hp
  end

  test "a Safety Wall on the target blocks the strike", %{caster: caster, id: id, mob: mob} do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    {x, y} = @mob_cell

    assert {:ok, _caster} =
             MgSafetywall.cast(
               get_player_state(caster.pid),
               {:ground, x, y},
               1,
               MgSafetywall.definition()
             )

    assert_eventually(fn -> StatusStorage.has_status?(:mob, mob.unit_id, :sc_safetywall) end)

    cast_kirikage(caster, mob.unit_id)

    assert_eventually(fn -> not StatusStorage.has_status?(:player, id, :sc_hiding) end)
    assert_landed_revealed_and_paid(caster, id)
    assert get_mob_state(mob.pid).hp == @mob_hp
  end

  describe "kirikage step target gone" do
    test "a target that died before the strike is not struck, and the cast stays paid",
         %{mob: mob} = ctx do
      lose_target_before_strike(ctx, mob.unit_id, fn ->
        MobSession.apply_damage(mob.pid, @mob_hp)
        :sys.get_state(mob.pid)
      end)
    end

    test "a target a script removed before the strike is not struck, and the cast stays paid",
         %{mob: mob} = ctx do
      lose_target_before_strike(ctx, mob.unit_id, fn -> MobSession.script_kill(mob.pid) end)
    end

    test "a target whose session stopped before the strike is not struck, and the cast stays paid",
         %{mob: mob} = ctx do
      lose_target_before_strike(ctx, mob.unit_id, fn -> MobSession.stop(mob.pid) end)
    end

    test "a player target that logged out before the strike is not struck, and the cast stays paid",
         ctx do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> MapFlags.clear_runtime("prontera", :pvp) end)

      target_character = insert(:character, base_level: 60)

      target =
        start_player_session(
          character: target_character,
          map_name: "prontera",
          position: @mob_cell
        )

      lose_target_before_strike(ctx, target_character.id, fn ->
        PlayerSession.disconnect(target.pid)
      end)
    end
  end

  defp lose_target_before_strike(%{caster: caster, id: id}, target_id, lose) do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    {:ok, once} = Agent.start_link(fn -> true end)

    stub(TouchHandler, :scan, fn state ->
      if Agent.get_and_update(once, &{&1, false}), do: lose.()
      state
    end)

    flush_packets()
    cast_kirikage(caster, target_id)

    assert_eventually(fn -> not StatusStorage.has_status?(:player, id, :sc_hiding) end)
    assert_landed_revealed_and_paid(caster, id)
    assert Process.alive?(caster.pid)
    refute_receive {:packet_sent, %SkillDamage{skill_id: @kirikage}, _}, 200
  end

  defp cast_kirikage(caster, target_id) do
    simulate_incoming_message(caster.pid, %SkillCast{
      skill_id: @kirikage,
      level: 5,
      target_id: target_id
    })
  end

  defp assert_landed_revealed_and_paid(caster, id) do
    landed = get_player_state(caster.pid)
    {mob_x, mob_y} = @mob_cell

    assert abs(landed.x - mob_x) <= 1 and abs(landed.y - mob_y) <= 1
    refute {landed.x, landed.y} == @mob_cell
    refute StatusStorage.has_status?(:player, id, :sc_hiding)

    spent = if GameMode.mode() == :renewal, do: 14, else: 22
    assert landed.stats.current_state.sp == 100 - spent
  end
end
