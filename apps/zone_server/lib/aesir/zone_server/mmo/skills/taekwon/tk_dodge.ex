defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkDodge do
  @moduledoc """
  Tumbling (TK_DODGE) toggles the Tumbling stance (`sc_dodge`) for one SP in
  either game mode; the stance blocks hits (`StatusEffect.Effects.Dodge`).
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 420,
    name: :tk_dodge,
    display_name: "Tumbling",
    requires: [],
    max_level: 1,
    target_type: :self,
    shows_own_effect: true,
    sp_cost: [1],
    toggleable: true,
    status: :sc_dodge

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo, as: Combo

  @behaviour Active

  @impl Active
  def cast(caster, _target, level, definition), do: Combo.toggle_stance(caster, level, definition)
end
