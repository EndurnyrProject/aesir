defmodule Aesir.ZoneServer.Mmo.Skills.Paladin.PaSacrifice do
  @moduledoc """
  Martyr's Reckoning (PA_SACRIFICE). Self-casts SC_SACRIFICE for 100 SP: the
  caster's next five ordinary swings become max-HP strikes that ignore DEF and
  FLEE and cost 9% max HP each (see `StatusEffect.Effects.Sacrifice`). The
  status has no timer; it ends when the fifth swing is spent.

  Renewal: no after-cast delay, and the strike ignores Guard, the attacker's
  ATK cards and the non-critical damage bonus. Pre-renewal: a 2 s after-cast
  delay, and Guard, ATK cards and the bonus apply. The strike formula is
  shared. Player-only: the mechanic converts the holder's
  basic attacks, which mobs do not route through the replacement seam.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 368,
    name: :pa_sacrifice,
    shows_own_effect: true,
    masteries: :none,
    ignore_status_skill_ratio: true,
    ignore_atk_percent: [renewal: true, pre_renewal: false],
    element_after_defense: true,
    allow_perfect_dodge: true,
    ignore_atk_card: [renewal: true, pre_renewal: false],
    ignore_auto_guard: [renewal: true, pre_renewal: false],
    ignore_cicada: [renewal: true, pre_renewal: false],
    ignore_flee: true,
    requires: [],
    status: :sc_sacrifice,
    display_name: "Martyr's Reckoning",
    max_level: 5,
    ignore_noncrit_atk_bonus: [renewal: true, pre_renewal: false],
    target_type: :self,
    sp_cost: List.duplicate(100, 5),
    after_cast_delay: [renewal: List.duplicate(0, 5), pre_renewal: List.duplicate(2_000, 5)]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(%PlayerState{character_id: id} = caster, _target, level, definition) do
    outcome =
      StatusInterpreter.apply_status(:player, id, :sc_sacrifice,
        val1: level,
        val2: 5,
        caster_id: id
      )

    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end

  def cast(%MobState{}, _target, _level, _definition), do: {:error, :player_only}
end
