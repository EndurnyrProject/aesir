defmodule Aesir.ZoneServer.Mmo.Skills.Sage.SaReverseorcish do
  @moduledoc "Grampus Morph gives the selected unit an orc face for twenty minutes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 294,
    name: :sa_reverseorcish,
    display_name: "Grampus Morph",
    max_level: 1,
    requires: [],
    is_npc: true,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    sp_cost: [1],
    duration: [1_200_000],
    status: :sc_orcish

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.StatusCast

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: StatusCast

  @impl Active
  def mob_cast(caster, {:unit, type, id}, level, definition, _row) do
    with {:ok, _} <- cast(caster, {:unit, {type, id}}, level, definition), do: :ok
  end
end
