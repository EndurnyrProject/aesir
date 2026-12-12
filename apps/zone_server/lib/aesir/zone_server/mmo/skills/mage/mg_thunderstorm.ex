defmodule Aesir.ZoneServer.Mmo.Skills.Mage.MgThunderstorm do
  @moduledoc """
  Thunderstorm (MG_THUNDERSTORM). Ground-targeted, short-lived skill-unit.

  As a `target_type: :ground` skill, `use Skill` auto-derives the `cast/4` that
  places this unit at the target cell. The unit is one cell that lives for a
  single 100 ms pass and reaches every enemy within two cells of it (three from
  level 11) in line of sight from that cell: each takes the cast level's whole
  hit count at once, and a target outside the area takes none. If the caster is
  gone it deals no damage. SP and cooldown are deducted by the interpreter from
  the definition.

  Renewal: each pulse lands at the full magic ratio, and the cast is slow to
  start but scales gently with level, from 2.7 to 4.5 seconds of variable cast
  plus a flat 1.5 second fixed cast that only gear and buffs can shorten.

  Pre-renewal: each pulse lands at 80% of the magic ratio, and there is no fixed
  cast component at all - the whole cast is variable and grows by a full second
  per level, from 1 second at level 1 to 10 seconds at level 10, so DEX alone
  decides how usable the higher levels are.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    id: 21,
    name: :mg_thunderstorm,
    hit: :multi_hit,
    dummy_unit: true,
    requires: [],
    display_name: "Thunderstorm",
    max_level: 10,
    target_type: :ground,
    damage_type: :damage,
    damage_kind: :magic,
    range: 9,
    element: :wind,
    splash_radius: 2,
    hit_interval: 1_000,
    cast_time: [
      renewal: [2700, 2900, 3100, 3300, 3500, 3700, 3900, 4100, 4300, 4500],
      pre_renewal: [1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10_000]
    ],
    fixed_cast_time: List.duplicate(1_500, 10),
    after_cast_delay: List.duplicate(2_000, 10),
    sp_cost: [29, 34, 39, 44, 49, 54, 59, 64, 69, 74]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  @behaviour Ground

  @doc """
  Percentage of the caster's magic attack each pulse deals in `mode`.

  Renewal pulses at full strength; classic keeps the older 20-point reduction.
  """
  @spec skill_ratio(GameMode.t()) :: pos_integer()
  def skill_ratio(:renewal), do: 100
  def skill_ratio(:pre_renewal), do: 80

  @impl Ground
  def on_place(%Group{center: center, level: level}) do
    {:ok,
     %{
       cells: [center],
       state: %{},
       interval: definition().hit_interval,
       duration: 100,
       unit_range: if(level >= 11, do: 3, else: 2),
       path_check: true
     }}
  end

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{} = group, _cell, refs) do
    case Combat.resolve_combatant(group.caster_id) do
      {:ok, caster} -> SplashTargets.eligible(refs, caster)
      {:error, _reason} -> []
    end
  end

  @impl Ground
  def on_unit_hit(%Group{} = group, _cell, {unit_type, target_id}, _now) do
    with {:ok, caster} <- Combat.resolve_combatant(group.caster_id) do
      hit(group, definition(), caster, unit_type, target_id)
    end

    {:ok, group}
  end

  @spec hit(Group.t(), struct(), struct(), atom(), integer()) :: :ok
  defp hit(%Group{level: level} = group, definition, caster, unit_type, target_id) do
    Combat.apply_skill_unit_damage(
      caster,
      unit_type,
      target_id,
      group.skill_id,
      level,
      definition.element,
      skill_ratio(GameMode.mode()),
      hit_divisions: level
    )

    :ok
  end
end
