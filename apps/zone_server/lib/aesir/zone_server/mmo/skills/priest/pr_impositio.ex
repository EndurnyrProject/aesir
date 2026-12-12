defmodule Aesir.ZoneServer.Mmo.Skills.Priest.PrImpositio do
  @moduledoc """
  Impositio Manus (PR_IMPOSITIO). Raises weapon attack by 5 per level (renewal also
  raises magic attack by the same amount).

  Renewal: a self-cast that also reaches every living same-map party member within
  18 cells, lasting 2 minutes, for 59 to 71 SP with a 1 s cast plus 0.5 s fixed, a
  1 s delay, and a 30 s cooldown. Pre-renewal: a single-target support cast at 9
  cells lasting 1 minute, for 13 to 25 SP with no cast and a 3 s delay. A higher
  level already active is replaced by the new cast in both modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 66,
    name: :pr_impositio,
    status: :sc_impositio,
    display_name: "Impositio Manus",
    max_level: 5,
    target_type: [renewal: :self, pre_renewal: :target_ally],
    damage_kind: :magic,
    shows_own_effect: true,
    effect_source: [renewal: :target, pre_renewal: :caster],
    range: 9,
    splash_radius: [renewal: 18, pre_renewal: 0],
    sp_cost: [renewal: [59, 62, 65, 68, 71], pre_renewal: [13, 16, 19, 22, 25]],
    cast_time: [renewal: List.duplicate(1_000, 5), pre_renewal: []],
    fixed_cast_time: [renewal: List.duplicate(500, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(1_000, 5), pre_renewal: List.duplicate(3_000, 5)],
    cooldown: [renewal: List.duplicate(30_000, 5), pre_renewal: []],
    duration: [renewal: List.duplicate(120_000, 5), pre_renewal: List.duplicate(60_000, 5)]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skills.Shared.PartySplash
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, :self, level, %{target_type: :self} = definition) do
    PartySplash.buff(caster, definition, level, params(caster_id, level, definition))
    {:ok, caster}
  end

  def cast(%{character_id: caster_id} = caster, target, level, definition) do
    {type, id} = Active.target_unit_ref(caster, target)
    params = params(caster_id, level, definition)
    outcome = StatusInterpreter.apply_status(type, id, :sc_impositio, params)
    Effect.show(caster, target, level, definition, outcome)
    {:ok, caster}
  end

  defp params(caster_id, level, definition) do
    [
      val1: level,
      val2: 5 * level,
      caster_id: caster_id,
      duration: Definition.table_at_level(definition.duration, level)
    ]
  end
end
