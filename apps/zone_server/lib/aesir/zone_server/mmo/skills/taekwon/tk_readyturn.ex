defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkReadyturn do
  @moduledoc "Toggles Roundhouse Stance for one SP in either game mode."

  use Aesir.ZoneServer.Mmo.Skill,
    id: 416,
    name: :tk_readyturn,
    display_name: "Roundhouse Stance",
    requires: [],
    max_level: 1,
    target_type: :self,
    shows_own_effect: true,
    sp_cost: [1],
    toggleable: true,
    status: :sc_readyturn

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo, as: Combo

  @behaviour Active

  @impl Active
  def begin_attempt(caster, _target, _level, _definition), do: Combo.stance_attempt(caster)

  @impl Active
  def cast(caster, _target, level, definition), do: Combo.toggle_stance(caster, level, definition)
end
