defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHolylight do
  @moduledoc """
  Holy Light (AL_HOLYLIGHT). Acolyte quest skill: a single-target holy magic
  attack at 125 percent MATK. A hit still carrying damage when it reaches the
  target's Kyrie Eleison spends the barrier and ends it (see `Kyrie`).

  The ratio does not scale with base level. A Priest-linked caster strikes at
  625 percent MATK. The cast needs only the ordinary modified SP to start, but
  spends five times that cost, capped at the SP held. Equipment procs pay the
  same charge without an SP check. Holy Light ends Platinum Alter before striking.

  Renewal: single level, fifteen SP, range nine, an 800ms variable cast plus a
  fixed 200ms, no after-cast delay.

  Pre-renewal: a flat two-second cast with no fixed component. Element, ratio,
  range, cost and the barrier ending are identical in both modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 156,
    name: :al_holylight,
    requires: [],
    display_name: "Holy Light",
    max_level: 1,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :holy,
    range: 9,
    cast_time: [renewal: [800], pre_renewal: [2_000]],
    fixed_cast_time: [renewal: [200], pre_renewal: []],
    sp_cost: [15],
    quest_skill: true,
    quest_owner_job: :acolyte

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  def dynamic_cost(caster, _target, level, definition) do
    sp = Cost.resolve_sp(caster, definition, level)
    %Cost{sp_requirement: sp, sp: sp * link_factor(caster)}
  end

  @impl Active
  def cast(caster, {:unit, target_id}, level, definition) do
    StatusInterpreter.remove_status(target_unit_type(target_id), target_id, :sc_p_alter)

    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 125 * link_factor(caster),
      element: definition.element,
      skip_range: true
    ]

    case Combat.execute_magic_attack(caster, target_id, opts) do
      {:ok, _ref} -> {:ok, caster}
      {:error, _reason} = error -> error
    end
  end

  defp link_factor(%PlayerState{character_id: id}),
    do: if(SoulLink.held?({:player, id}, :priest), do: 5, else: 1)

  defp link_factor(_caster), do: 1

  defp target_unit_type(target_id) do
    if UnitRegistry.unit_exists?(:mob, target_id), do: :mob, else: :player
  end
end
