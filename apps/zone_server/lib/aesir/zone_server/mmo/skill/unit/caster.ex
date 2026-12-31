defmodule Aesir.ZoneServer.Mmo.Skill.Unit.Caster do
  @moduledoc """
  Reads the caster for one field action. Only a field placed during a redirect
  can have a player still on another node, that of the session that placed it.
  This node's registry supplies the player once it arrived. Until then the
  placing session's node does, also between the handover and the arrival, when
  no session has a row of the player. The field keeps no combat values.
  """

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.SkillHeal
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.ProcessRegistry
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typep projection :: :presence | :combatant | :healing
  @typep value :: :alive | :dead | Combatant.t() | SkillHeal.caster()

  @doc "The combatant for target selection or a single strike."
  @spec combatant(Group.t()) :: {:ok, Combatant.t()} | {:error, atom()}
  def combatant(%Group{caster_type: :player, redirect_pid: pid} = group) when is_pid(pid),
    do: read(group, :combatant)

  def combatant(%Group{caster_type: type, caster_id: id}), do: Combat.resolve_combatant(type, id)

  @doc "The combatant for fields that resolve a bare unit id locally."
  @spec by_id(Group.t()) :: {:ok, Combatant.t()} | {:error, atom()}
  def by_id(%Group{redirect_pid: nil, caster_id: id}), do: Combat.resolve_combatant(id)
  def by_id(group), do: combatant(group)

  @doc "The caster inputs to this strike's healing calculation."
  @spec healing(Group.t()) :: {:ok, SkillHeal.caster()} | {:error, atom()}
  def healing(%Group{caster_type: :player, redirect_pid: pid} = group) when is_pid(pid),
    do: read(group, :healing)

  def healing(%Group{caster_type: type, caster_id: id}) do
    with {:ok, {_, caster, _}} <- UnitRegistry.get_unit(type, id),
         do: {:ok, SkillHeal.caster(caster)}
  end

  @doc """
  Whether the caster is on the map. A player who died there is distinct from one
  who left. `:unconfirmed` is neither: its node did not answer, or its session is
  still arriving here.
  """
  @spec presence(Group.t()) :: :alive | :dead | :gone | :unconfirmed
  def presence(group) do
    case read(group, :presence) do
      {:ok, presence} -> presence
      {:error, :not_found} -> :gone
      {:error, :unconfirmed} -> :unconfirmed
    end
  end

  defp read(%Group{caster_id: id, map_name: map, redirect_pid: source}, projection) do
    # The arrival can complete between the first two reads.
    with :not_here <- read_here(id, map, projection),
         :not_here <- ask_source(source, id, map, projection),
         :not_here <- read_here(id, map, projection) do
      {:error, if(arriving?(id), do: :unconfirmed, else: :not_found)}
    end
  end

  defp read_here(id, map, projection) do
    with {:ok, {_, %PlayerState{} = player, pid}} <- UnitRegistry.get_unit(:player, id),
         true <- is_pid(pid) and node(pid) == node() and Process.alive?(pid) do
      on_map(player, map, projection)
    else
      _missing -> :not_here
    end
  end

  # The source can end once it handed the player over. The session taking over
  # holds the character's name here before it has the player's row.
  defp arriving?(id), do: Registry.lookup(ProcessRegistry, {:player_session, id}) != []

  defp ask_source(source, id, map, projection) do
    :erpc.call(node(source), __MODULE__, :read_source, [source, id, map, projection], 1_000)
  catch
    :error, {:erpc, reason} when reason in [:timeout, :noconnection] -> {:error, :unconfirmed}
  end

  @doc """
  Reads the player of the placing session on its node, without calling the session:
  its registry row, or the player it handed over while the arrival is unconfirmed.
  """
  @spec read_source(pid(), integer(), String.t(), projection()) ::
          {:ok, value()} | {:error, :not_found} | :not_here
  def read_source(source, id, map, projection) do
    # A zone that stops ends its sessions before its tables.
    case Process.alive?(source) && source_player(source, id) do
      %PlayerState{} = player -> on_map(player, map, projection)
      _none -> :not_here
    end
  end

  defp source_player(source, id) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_, player, ^source}} -> player
      _handed_over -> UnitRegistry.exported(source)
    end
  end

  defp on_map(%PlayerState{map_name: map} = player, map, projection),
    do: {:ok, project(player, projection)}

  defp on_map(_elsewhere, _map, _projection), do: {:error, :not_found}

  defp project(%PlayerState{action_state: :dead}, :presence), do: :dead
  defp project(_player, :presence), do: :alive
  defp project(player, :healing), do: SkillHeal.caster(player)
  defp project(player, :combatant), do: PlayerState.to_combatant(player)
end
