defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcCallslave do
  @moduledoc """
  Call Slave (NPC_CALLSLAVE) recalls the caster's existing followers on its
  current map to random cells within two cells of it. It creates no monsters
  and does not read the row's species values. Both modes agree.

  Not learnable by players: `cast/4` is a stub, the mob executor always
  dispatches through `mob_cast/5`.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    effect_source: :none,
    id: 352,
    name: :npc_callslave,
    hit: :normal,
    requires: [],
    display_name: "Call Slave",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    is_npc: true,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.Slaves

  @behaviour Active

  @doc "Mob-only skill; a player can never learn or cast it."
  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:error, :mob_only}
  def cast(_caster, _target, _level, _definition), do: {:error, :mob_only}

  @impl Active
  @spec mob_cast(MobState.t(), term(), pos_integer(), Definition.t(), map()) ::
          :ok | {:error, term()}
  def mob_cast(%MobState{} = caster, _raw_target, _level, _definition, _row) do
    Slaves.recall(caster)
  end
end
