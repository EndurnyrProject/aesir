defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoSteelbody do
  @moduledoc """
  Mental Strength (MO_STEELBODY), a self-buff that greatly reduces incoming damage.

  Renewal: a 2.5 s cast plus 2.5 s fixed; the status divides incoming damage by
  ten. Pre-renewal: a 5 s cast; the status sets hard DEF and MDEF to 90 instead.
  Both slow the walk to 200 ms per cell, cut attack speed by 25%, and block skills.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    id: 268,
    name: :mo_steelbody,
    cast_cancel: false,
    status: :sc_steelbody,
    display_name: "Mental Strength",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: List.duplicate(200, 5),
    sphere_cost: List.duplicate(5, 5),
    cast_time: [renewal: List.duplicate(2_500, 5), pre_renewal: List.duplicate(5_000, 5)],
    fixed_cast_time: [renewal: List.duplicate(2_500, 5), pre_renewal: []],
    duration: [30_000, 60_000, 90_000, 120_000, 150_000]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, :self, level, definition) do
    params = [
      val1: level,
      caster_id: caster_id,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    outcome = StatusInterpreter.apply_status(:player, caster_id, :sc_steelbody, params)
    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
