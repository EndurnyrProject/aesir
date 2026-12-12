defmodule Aesir.ZoneServer.Mmo.Skills.LordKnight.LkBerserk do
  @moduledoc """
  Berserk (LK_BERSERK) applies the five-minute self-buff in both Renewal and
  pre-renewal. The status handles the mode-specific ATK and ASPD bonuses,
  healing, action restrictions, HP drain and expiry penalty.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 359,
    name: :lk_berserk,
    shows_own_effect: true,
    display_name: "Berserk",
    max_level: 1,
    duration2: [10_000],
    target_type: :self,
    status: :sc_berserk,
    sp_cost: [200],
    duration: [300_000]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(caster, :self, level, definition), do: apply_buff(caster, level, definition)
  def cast(caster, {:unit, _id}, level, definition), do: apply_buff(caster, level, definition)

  defp apply_buff(caster, level, definition) do
    type = caster.__struct__.get_unit_type(caster)
    id = caster.__struct__.get_unit_id(caster)

    outcome =
      Interpreter.apply_status(type, id, :sc_berserk,
        val1: level,
        duration: Definition.table_at_level(definition.duration, level),
        caster_id: id
      )

    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
