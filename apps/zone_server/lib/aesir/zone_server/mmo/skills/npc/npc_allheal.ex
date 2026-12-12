defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcAllheal do
  @moduledoc """
  NPC Heal (NPC_ALLHEAL). Fully restores the target mob's HP.

  Mob-only skill: rows target `self` or `friend`, both of which the Executor
  resolves and adapts to `{:unit, mob_instance_id}` before calling `cast/4`.
  The heal asks the target for its whole max HP; the target shows Heal's
  effect with the HP it accepted (0 in Frenzy or at full HP) and no source.
  A target in Hermode or immune to magic is neither healed nor shown.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    effect_source: :none,
    id: 687,
    name: :npc_allheal,
    requires: [],
    display_name: "Heal (NPC)",
    max_level: 50,
    target_type: :target_ally,
    damage_type: :no_damage,
    is_npc: true,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @heal_skill_id 28

  @impl Active
  @doc """
  Fully heals the target mob, or errors with `:target_gone` when it no longer
  exists (e.g. it died between the Executor resolving the target and this call).
  """
  @spec cast(Active.caster(), {:unit, integer()}, pos_integer(), struct()) ::
          {:ok, Active.caster()} | {:error, :target_gone}
  def cast(caster, {:unit, target_id}, _level, _definition) do
    target = {:mob, target_id}

    if StatusStorage.has_status?(:mob, target_id, :sc_hermode) or MagicDefense.immune?(target),
      do: {:ok, caster},
      else: heal(caster, target)
  end

  defp heal(caster, {:mob, target_id}) do
    case UnitRegistry.get_unit(:mob, target_id) do
      {:ok, {_module, %MobState{calculated: calculated}, pid}} ->
        MobSession.heal(pid, calculated.max_hp, {0, @heal_skill_id})
        {:ok, caster}

      {:error, :not_found} ->
        {:error, :target_gone}
    end
  end
end
