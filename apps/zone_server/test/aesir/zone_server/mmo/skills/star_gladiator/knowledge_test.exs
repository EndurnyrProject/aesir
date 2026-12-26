defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.KnowledgeTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Knowledge
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry
  setup :setup_ets_tables

  setup do
    player =
      build(:player_state,
        map_name: "prontera",
        star_gladiator: %StarGladiator{feel_sun: "prontera"},
        stats: %{
          combat_stats: %CombatStats{},
          progression: %{job_id: 4047, learned_skills: %{443 => 3, 681 => 1}}
        }
      )

    UnitRegistry.register_player(player, self())
    %{player: player, id: player.character_id}
  end

  test "only a marked login starts Knowledge, a marked timeout holds until warp", %{
    player: p,
    id: id
  } do
    StatusStorage.apply_status(:player, id, :sc_miracle, val1: 1)
    Knowledge.login(%{p | map_name: "izlude"})
    Knowledge.warp(id)
    refute held(id)
    Knowledge.login(p)
    first = held(id)
    assert first.expires_at - first.started_at == 600_000
    assert Interpreter.renewed?(:player, id, first)
    assert is_nil(held(id).expires_at)
    Knowledge.warp(id)
    next = held(id)
    assert next.expires_at - next.started_at == 600_000
    refute Interpreter.renewed?(:player, id, first)
    assert held(id) == next
    UnitRegistry.register_player(%{p | star_gladiator: %StarGladiator{}}, self())
    refute Interpreter.renewed?(:player, id, next)
  end

  test "the running limit includes earlier bonuses but not universal carry", %{player: p, id: id} do
    stats = p.stats
    stats = put_in(stats.modifiers.passive, %{max_weight_bonus: 12_007})
    base = Weight.max_weight(put_in(stats.progression.learned_skills, %{}))
    Knowledge.login(p)
    boosted = Calculator.apply_status_effects(stats, id)
    limit = base + div(base * 3, 10) + 2_000
    assert Weight.max_weight(boosted) == limit
    refute Weight.would_exceed?(%{}, boosted, limit)
    assert Weight.would_exceed?(%{}, boosted, limit + 1)
    Interpreter.remove_status(:player, id, :sc_knowledge)
    assert Weight.max_weight(Calculator.apply_status_effects(boosted, id)) == base + 2_000
  end

  defp held(id), do: StatusStorage.get_status(:player, id, :sc_knowledge)
end
