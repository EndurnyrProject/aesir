defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtPower do
  @moduledoc """
  Beast Strafing (HT_POWER). A spirit skill: a Hunter with Double Strafe 10
  holds it while under a soul link.

  Usable only while the window the caster's own Double Strafe opened lasts
  (see `Monk.Combo`), and refused silently otherwise. One ranged bow attack
  shown as two hits, each at 50 percent of the attack plus 8 percent per point
  of STR, from nine cells away plus the caster's Vulture's Eye level. One hit
  roll and one damage calculation cover both, and it cannot crit.

  Only Brute, Insect and Doram targets are struck. On any other race the cast
  still spends its 12 SP and its arrow, but nothing is attacked, so the window
  stays open too.

  Renewal and pre-renewal differ only in the after-cast delay: a tenth of a
  second in renewal, none in pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 499,
    name: :ht_power,
    hit: :multi_hit,
    requires: [],
    display_name: "Beast Strafing",
    max_level: 1,
    target_type: :target_enemy,
    damage_type: :damage,
    range: 9,
    vulture_range: true,
    hit_count: 2,
    require_ammo: [:arrow],
    ammo_qty: [1],
    require_weapon: [:bow],
    sp_cost: [12],
    after_cast_delay: [renewal: [100], pre_renewal: []],
    spirit_skill: true

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats

  @behaviour Active

  @struck_races [:brute, :insect, :player_doram]

  @doc """
  A player starts it only while the window after their Double Strafe is open;
  otherwise it is refused silently.
  """
  @impl Active
  def begin_attempt(%PlayerState{combo: combo} = caster, _target, _level, _definition) do
    with :ok <- Combo.check(combo, :beast_strafing, System.monotonic_time(:millisecond)),
         do: {:ok, caster}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def cast(caster, {:unit, target_id}, level, definition) do
    with {:ok, %{race: race}} when race in @struck_races <- Combat.resolve_combatant(target_id),
         :ok <-
           Combat.execute_skill_attack(caster, target_id,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: 50 + 8 * caster_str(caster),
             hit_divisions: Definition.hit_count_at_level(definition, level),
             skip_crit: true,
             skip_range: true
           ) do
      {:ok, caster}
    else
      {:ok, _other_race} -> {:ok, caster}
      {:error, _reason} = error -> error
    end
  end

  defp caster_str(%PlayerState{stats: stats}), do: PlayerStats.get_effective_stat(stats, :str)
  defp caster_str(caster), do: caster.__struct__.to_combatant(caster).base_stats.str
end
