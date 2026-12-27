defmodule Aesir.ZoneServer.Mmo.Skill.StatusCast do
  @moduledoc "Applies a skill's declared status at the cast level to its selected target."

  alias Aesir.ZoneServer.Mmo.Element
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @doc "Shows the result of the status start without failing the completed cast."
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
  def cast(caster, target, level, definition), do: start(caster, target, level, definition, 0)

  @doc "Passes the skill's defense element to Elemental Change. Neutral requests a random element."
  @spec cast_element(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
  def cast_element(caster, target, level, definition),
    do: start(caster, target, level, definition, Element.id(definition.element))

  defp start(caster, target, level, definition, value) do
    {source_type, source_id} = Active.target_unit_ref(caster, :self)
    {target_type, target_id} = Active.target_unit_ref(caster, target)

    started =
      Interpreter.apply_status(target_type, target_id, definition.status,
        val1: level,
        val2: value,
        duration: Definition.table_at_level(definition.duration, level),
        caster_id: source_id,
        source_id: source_id,
        source_type: source_type
      )

    Effect.show(caster, target, level, definition, started)
    {:ok, caster}
  end
end
