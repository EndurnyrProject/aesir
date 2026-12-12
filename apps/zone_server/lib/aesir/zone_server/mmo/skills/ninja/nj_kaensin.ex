defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKaensin do
  @moduledoc """
  Crimson Fire Formation lays a square of flames around the caster, leaving
  the centre empty. It clears the caster's element fields before checking the
  cells. Even if all cells are blocked, the cast spends a Flame Stone.

  Each cell burns each enemy on it once per 100 ms pass at 50% magic damage,
  sharing a budget of `div(level + 1, 2) + 4` strikes. A spent cell disappears
  immediately; unspent cells last 20 seconds. The strikes have no innate
  knockback and grant no protection against flinching. The ground effects
  are the same in both modes. The formation survives its caster's death but
  ends on departure. A player who dies without leaving the map can still deal
  damage; a missing caster cannot trigger a strike.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 535,
    name: :nj_kaensin,
    shows_own_effect: true,
    effect_source: :none,
    hit: :multi_hit,
    display_name: "Crimson Fire Formation",
    max_level: 10,
    requires: [],
    target_type: :self,
    damage_type: :damage,
    damage_kind: :magic,
    element: :fire,
    hit_count: 1,
    sp_cost: List.duplicate(25, 10),
    item_cost: [%{id: 7521, amount: 1}],
    cast_time: [
      renewal: [4800, 4400, 4000, 3600, 3200, 2800, 2400, 2000, 1600, 1200],
      pre_renewal: [6000, 5500, 5000, 4500, 4000, 3500, 3000, 2500, 2000, 1500]
    ],
    fixed_cast_time: [
      renewal: [1200, 1100, 1000, 900, 800, 700, 600, 500, 400, 300],
      pre_renewal: []
    ],
    after_cast_delay: List.duplicate(1000, 10),
    unit_duration: List.duplicate(20_000, 10)

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.Skills.Sage.ElementField

  @behaviour Active
  @behaviour Ground

  @impl Active
  def cast(caster, _target, level, _definition) do
    case Unit.place(caster, :nj_kaensin, level, {caster.x, caster.y}) do
      {:ok, _group} -> {:ok, caster}
      {:error, reason} -> if Unit.paid_refusal?(reason), do: {:ok, caster}, else: {:error, reason}
    end
  end

  @impl Ground
  def on_place(%Group{center: {x, y}, level: level}) do
    cells = for dy <- 2..-2//-1, dx <- -2..2, {dx, dy} != {0, 0}, do: {x + dx, y + dy}
    budget = div(level + 1, 2) + 4

    {:ok,
     %{
       cells: cells,
       state: %{cell_budget: Map.new(cells, &{&1, budget})},
       interval: 100,
       duration: 20_000,
       unit_range: 0,
       path_check: true,
       lifecycle_policy: %LifecyclePolicy{
         family_companion: ElementField.family(),
         on_caster_death: :skip_action
       }
     }}
  end

  @impl Ground
  def schedule(%Group{} = group, _rng), do: {:ok, %{group | next_tick_at: nil}}

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{} = group, _cell, refs) do
    case Combat.resolve_combatant(group.caster_type, group.caster_id) do
      {:ok, caster} -> SplashTargets.eligible(refs, caster)
      {:error, _reason} -> []
    end
  end

  @impl Ground
  def on_unit_hit(%Group{state: %{cell_budget: budgets} = state} = group, cell, {type, id}, _now) do
    case Combat.resolve_combatant(group.caster_type, group.caster_id) do
      {:ok, caster} ->
        Combat.apply_skill_unit_damage(
          caster,
          type,
          id,
          group.skill_id,
          group.level,
          :fire,
          50,
          []
        )

        left = Map.fetch!(budgets, cell) - 1
        group = %{group | state: %{state | cell_budget: Map.put(budgets, cell, left)}}

        if left == 0 do
          {:ok, group, [{:remove_cells, group.group_id, [cell]}]}
        else
          {:ok, group}
        end

      {:error, _reason} ->
        {:ok, group}
    end
  end
end
