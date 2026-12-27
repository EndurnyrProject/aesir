defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcWeaponbraker do
  @moduledoc """
  Break Weapon grants the selected unit a 2% chance per level to break an
  enemy's weapon on a weapon hit for 30 seconds. Monster rows can select a
  target other than the caster despite the self cast type.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 343,
    name: :npc_weaponbraker,
    display_name: "Break weapon",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :self,
    damage_type: :damage,
    damage_kind: :none,
    duration: [30_000],
    status: :sc_weaponbreaker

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
