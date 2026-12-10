defmodule Aesir.ZoneServer.Mmo.Combat.CombatPermissions do
  @moduledoc """
  Whether a source may act on a target: account-group combat bans of the
  source's master, and attack immunity of the target's master.

  A master is the unit a side answers to: a player is its own, a homunculus
  and a player-owned monster answer to their owner, a skill unit to the unit
  that placed it, followed up the chain (a skill unit placed by a player's
  summon answers to that player). The chain stops at an owner that is not
  registered, leaving the last registered unit as the master.

  A source passed as a ref must already be its master. A target ref is
  resolved through the registry. A `Combatant` resolves through its
  `master_root`, otherwise its social root.
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.Relationship
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typedoc "A registered combat flag: a group ban, or attack immunity."
  @type flag :: PortalAccess.combat_ban() | :immune

  @typedoc "A side of a check: a combatant, or a unit reference."
  @type side :: Combatant.t() | Ref.t()

  @doc """
  Whether the source's master is a registered player whose group bans it from
  the target's master: `:pvm` against a monster, `:pvp` against a player,
  itself included. Applies to every target check, whatever its relation.
  """
  @spec blocked?(side(), side()) :: boolean()
  def blocked?(source, target) do
    case source_master(source) do
      {:player, id} ->
        bans = MapSet.delete(UnitRegistry.combat_flags(id), :immune)
        MapSet.size(bans) > 0 and banned?(bans, target_master(target))

      _not_player ->
        false
    end
  end

  @doc """
  Whether the target's master is a registered player immune to attacks and the
  source's master is another unit. Applies only to enemy checks.
  """
  @spec immune?(side(), side()) :: boolean()
  def immune?(source, target) do
    case immunity_master(target) do
      {:player, id} = master ->
        MapSet.member?(UnitRegistry.combat_flags(id), :immune) and
          source_master(source) != master

      _not_player ->
        false
    end
  end

  defp banned?(bans, {:mob, _id}), do: MapSet.member?(bans, :pvm)
  defp banned?(bans, {:player, _id}), do: MapSet.member?(bans, :pvp)
  defp banned?(_bans, _master), do: false

  # An unregistered master has no flags and is never the immune target's own
  # master, so a source climbs its owners without presence checks.
  defp source_master(%Combatant{master_root: nil} = combatant),
    do: Relationship.social_root(combatant)

  defp source_master(%Combatant{master_root: root}), do: top_owner(root)
  defp source_master({_type, _id} = ref), do: ref

  defp target_master(%Combatant{master_root: nil} = combatant),
    do: Relationship.social_root(combatant)

  defp target_master(%Combatant{unit_type: type, unit_id: id, master_root: root}),
    do: climb(Ref.new!(type, id), root)

  defp target_master({_type, _id} = ref), do: climb(ref, owner(ref))

  # Immunity lives only on a registered player, the top of any chain, so the
  # target's owners are climbed without presence checks.
  defp immunity_master(%Combatant{} = combatant), do: source_master(combatant)
  defp immunity_master({_type, _id} = ref), do: top_owner(ref)

  defp top_owner(ref) do
    case owner(ref) do
      nil -> ref
      owner -> top_owner(owner)
    end
  end

  defp climb(ref, nil), do: ref

  defp climb(ref, {type, id} = owner) do
    if UnitRegistry.unit_exists?(type, id), do: climb(owner, owner(owner)), else: ref
  end

  defp owner({:homunculus, id}) do
    case UnitRegistry.get_unit(:homunculus, id) do
      {:ok, {_module, %HomunculusState{owner_character_id: owner}, _pid}} -> {:player, owner}
      _missing -> nil
    end
  end

  defp owner({:mob, id}) do
    case UnitRegistry.get_unit(:mob, id) do
      {:ok, {_module, %MobState{owner_player_id: owner}, _pid}} when is_integer(owner) ->
        {:player, owner}

      _unowned ->
        nil
    end
  end

  defp owner({:skill_unit, _cell_id} = ref), do: CombatTarget.placer(ref)
  defp owner({_type, _id}), do: nil
end
