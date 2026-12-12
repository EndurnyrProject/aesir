defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcRevenge do
  @moduledoc """
  Revenge (NPC_REVENGE). Provokes the caster against a random unit attacking
  or casting at its master, among the first 30 within 14 cells in map block
  order. A missing master or an empty search leaves the caster unchanged.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    effect_source: :none,
    id: 333,
    name: :npc_revenge,
    display_name: "Revenge",
    requires: [],
    max_level: 1,
    target_type: :self,
    damage_kind: :none,
    damage_type: :no_damage,
    range: 0,
    is_npc: true

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.Attackers
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  def cast(_caster, _target, _level, _definition), do: {:error, :mob_only}

  @impl Active
  def mob_cast(%MobState{} = caster, _target, _level, _definition, _row) do
    with {type, id} = master_ref <- master_ref(caster),
         {:ok, {_module, master, _pid}} <- UnitRegistry.get_unit(type, id),
         {:ok, attacker} <- Attackers.random(master, master_ref) do
      {:ok, AIStateMachine.lock_target(caster, attacker, true)}
    else
      :none -> {:ok, caster}
      {:error, :not_found} -> {:ok, caster}
    end
  end

  defp master_ref(%MobState{owner_player_id: id}) when is_integer(id) and id > 0,
    do: {:player, id}

  defp master_ref(%MobState{master_id: id}) when is_integer(id) and id > 0, do: {:mob, id}
  defp master_ref(%MobState{}), do: :none
end
