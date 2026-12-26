defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.UnionCastTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: Status
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry
  setup :setup_ets_tables

  setup do
    p =
      build(:player_state,
        map_name: "prontera",
        stats: %{
          progression: %{job_id: 4047, base_level: 90, job_level: 50, learned_skills: %{444 => 1}}
        }
      )

    p = %{p | stats: Calculator.calculate_stats(p.stats, p.character_id)}
    p = put_in(p.stats.current_state.sp, 100)
    UnitRegistry.register_player(p, self())
    %{p: p, id: p.character_id}
  end

  test "unlinked attempts lose only the adjusted SP without starting the delay", %{p: p, id: id} do
    assert {:error, :insufficient_sp} = cast(put_in(p.stats.current_state.sp, 99))
    assert {:error, :skill_failed, spent} = cast(p)
    assert spent.stats.current_state.sp == 0
    assert spent.act_delay_until == p.act_delay_until
    reduced = put_in(p.stats.modifiers.passive.sp_cost_rate, -25)
    assert {:error, :skill_failed, discounted} = cast(reduced)
    assert discounted.stats.current_state.sp == 25
    StatusStorage.apply_status(:player, id, :sc_miracle, val1: 1)
    assert {:error, :skill_failed, _} = cast(p)
    StatusStorage.apply_status(:player, id, :sc_spirit, val2: SoulLink.skill_id(:monk))
    assert {:error, :skill_failed, _} = cast(p)
    assert StatusStorage.has_status?(:player, id, :sc_spirit)
    refute StatusStorage.has_status?(:player, id, :sc_fusion)
  end

  test "Union exchanges Star Spirit for flight and can be ended at zero SP", %{p: p, id: id} do
    StatusStorage.apply_status(:player, id, :sc_spirit,
      val1: 1,
      val2: SoulLink.skill_id(:star_gladiator)
    )

    now = System.monotonic_time(:millisecond)
    assert {:ok, active} = cast(p)
    assert active.stats.current_state.sp == 0
    if GameMode.mode() == :pre_renewal, do: assert(active.act_delay_until >= now + 1000)
    refute StatusStorage.has_status?(:player, id, :sc_spirit)
    entry = StatusStorage.get_status(:player, id, :sc_fusion)
    assert entry.expires_at - entry.started_at == 600_000
    assert Status.get_all_modifiers(:player, id, %{}).move_haste2 == 25
    assert {:ok, _} = cast(%{active | act_delay_until: 0})
    refute StatusStorage.has_status?(:player, id, :sc_fusion)
  end

  defp cast(p), do: Interpreter.cast(p, 444, 1, :self)
end
