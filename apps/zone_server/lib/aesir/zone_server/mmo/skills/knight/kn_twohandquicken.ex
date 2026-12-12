defmodule Aesir.ZoneServer.Mmo.Skills.Knight.KnTwohandquicken do
  @moduledoc """
  Two-Hand Quicken (KN_TWOHANDQUICKEN). Self-casts SC_TWOHANDQUICKEN, the flat
  ASPD/HIT/CRIT buff that only holds while a two-handed sword is wielded (see
  `StatusEffect.Effects.TwoHandQuicken`'s `require_weapon` list).

  A player caster must have a two-handed sword equipped; a mob caster skips
  the check entirely, mirroring the other weapon-gated skills that keep the
  gate on the player validation path only.

  Always buffs the caster: a stray mob-skill row records this self-buff as
  `target: target` rather than `target: self`, which resolves to a `{:unit,
  id}` target instead of `:self` - `cast/4` treats both target shapes the
  same rather than buffing whatever that id happens to be.

  Renewal: a fixed +7 attack speed with +2 HIT per level and +(2 + level) CRIT while a two-handed sword is equipped, for 30 s per level. Pre-renewal: a 30 percent attack speed rate for the same duration and nothing else.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 60,
    name: :kn_twohandquicken,
    shows_own_effect: true,
    requires: [],
    status: :sc_twohandquicken,
    display_name: "Two-Hand Quicken",
    max_level: 10,
    target_type: :self,
    require_weapon: [:two_handed_sword],
    sp_cost: [14, 18, 22, 26, 30, 34, 38, 42, 46, 50],
    duration: [
      30_000,
      60_000,
      90_000,
      120_000,
      150_000,
      180_000,
      210_000,
      240_000,
      270_000,
      300_000
    ]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @fixed_aspd 7

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(caster, :self, level, definition), do: apply_buff(caster, level, definition)
  def cast(caster, {:unit, _id}, level, definition), do: apply_buff(caster, level, definition)

  @spec apply_buff(Active.caster(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  defp apply_buff(caster, level, definition) do
    unit_type = caster.__struct__.get_unit_type(caster)
    unit_id = caster.__struct__.get_unit_id(caster)
    duration = Definition.table_at_level(definition.duration, level)
    params = [val1: level, val2: @fixed_aspd, caster_id: unit_id, duration: duration]

    outcome = StatusInterpreter.apply_status(unit_type, unit_id, :sc_twohandquicken, params)
    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
