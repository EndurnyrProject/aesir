defmodule Aesir.ZoneServer.Mmo.Skill.ArmorChange do
  @moduledoc "Shared cast for Stone Skin and Anti Magic."

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @doc "Starts Armor Change with the casting skill's polarity and duration."
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
  def cast(caster, target, level, definition) do
    {source_type, source_id} = Active.target_unit_ref(caster, :self)
    {target_type, target_id} = Active.target_unit_ref(caster, target)

    started =
      Interpreter.apply_status(target_type, target_id, :sc_armorchange,
        val1: level,
        val2: definition.id,
        duration: Definition.table_at_level(definition.duration, level),
        caster_id: source_id,
        source_id: source_id,
        source_type: source_type
      )

    Effect.show(caster, target, level, definition, started)
    {:ok, caster}
  end
end
