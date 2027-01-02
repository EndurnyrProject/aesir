defmodule Aesir.ZoneServer.CombatMetrics do
  @moduledoc """
  Observes HP removed and deaths settled by the target. An active castle siege
  takes precedence over combat between different players and their units.
  """

  alias Aesir.Commons.Metrics
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typep owner :: pos_integer() | nil
  @typep target :: :player | :mob | :homunculus

  @doc "Counts one sourced HP loss, after mitigation and clamping to remaining HP."
  @spec damage(String.t() | nil, target(), owner(), Ref.t() | nil, integer()) :: :ok
  def damage(map, target, owner, attacker, amount) when amount > 0 and not is_nil(attacker) do
    if Metrics.enabled?() do
      source = if owner, do: UnitRegistry.controlling_player(attacker)

      if is_nil(owner) or source != owner do
        attrs = %{context: context(map, source, owner), target: Atom.to_string(target)}
        Metrics.record(:"aesir.combat.hits", 1, attrs)
        Metrics.record(:"aesir.combat.damage", amount, attrs)
      end
    end

    :ok
  end

  def damage(_map, _target, _owner, _attacker, _amount), do: :ok

  @doc "Records a settled player death, separately crediting a different player if known."
  @spec player_death(String.t(), pos_integer(), Ref.t() | nil) :: :ok
  def player_death(map, victim, attacker) do
    if Metrics.enabled?() do
      source = UnitRegistry.controlling_player(attacker)
      context = context(map, source, victim)

      Metrics.record(:"aesir.player.deaths", 1, %{
        context: context,
        cause: death_cause(attacker, victim)
      })

      credit_kill(context, "player", source, victim)
    end

    :ok
  end

  @doc "Records a final mob defeat using the reward owner already resolved for the lethal hit."
  @spec mob_defeat(String.t(), owner(), owner(), String.t()) :: :ok
  def mob_defeat(map, owner, killer, kind) do
    if Metrics.enabled?() do
      context = context(map, killer, owner)
      Metrics.record(:"aesir.mob.defeats", 1, %{context: context, kind: kind})
      credit_kill(context, "mob", killer, owner)
    end

    :ok
  end

  defp credit_kill(context, target, killer, owner)
       when is_integer(killer) and killer > 0 and killer != owner,
       do: Metrics.record(:"aesir.player.kills", 1, %{context: context, target: target})

  defp credit_kill(_context, _target, _killer, _owner), do: :ok

  defp context(map, source, owner) do
    cond do
      siege?(map) -> "woe"
      source && owner && source != owner -> "pvp"
      true -> "pve"
    end
  end

  defp siege?(map) do
    case CastleDb.by_map(map) do
      {:ok, castle} -> CastleStore.get(castle.id).siege_active?
      :error -> false
    end
  end

  defp death_cause({:player, id}, id), do: "self"
  defp death_cause({:player, _}, _), do: "player"
  defp death_cause({:mob, _}, _), do: "mob"
  defp death_cause({:homunculus, _}, _), do: "homunculus"
  defp death_cause(_, _), do: "other"
end
