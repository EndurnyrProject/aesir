defmodule Aesir.ZoneServer.Unit.SpecialEffect do
  @moduledoc """
  One-shot `EF_*` special-effect primitive.

  Status-agnostic: any system (skills, items, NPCs, GM commands, and the status
  apply path) can fire a fire-and-forget sprite burst on a unit. The readable
  `:ef_*` atom is resolved to its rAthena numeric id at send time via
  `Aesir.ZoneServer.Mmo.EffectId`.

  Best-effort: an unknown effect atom is logged and skipped, never raised.
  """

  require Logger

  alias Aesir.Net.SpecialEffect, as: SpecialEffectMsg
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.EffectId
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @typedoc """
  A unit identity: a `{unit_type, unit_id}` tuple, the same key used by
  `UnitRegistry` and `SpatialIndex`.
  """
  @type source_unit :: {Unit.unit_type(), integer()}

  @typedoc """
  Who receives the effect: every in-range player, the source unit itself, or one
  explicit player (rAthena's `SELF` on a block that is not the invoking player).
  """
  @type target :: :area | :self | {:player, integer()}

  @doc """
  Plays a one-shot `EF_*` effect originating from `source_unit`.

  `source_unit` is a `{unit_type, unit_id}` tuple. `effect` is a readable
  `:ef_*` atom (e.g. `:hit1`), resolved through `EffectId.id/1`, or a raw
  numeric effect id which is sent verbatim (rAthena scripts pass effect ids
  either as `EF_*` constants or bare integers). An atom that does not resolve
  logs a warning and sends nothing.

  `target`:
    - `:area` (default) — broadcasts to every player in view range of the unit.
    - `:self` — sends only to the source unit (treated as a player char id).
    - `{:player, char_id}` — sends only to that player, whoever the source is.
  """
  @spec play(source_unit(), atom() | integer(), target()) :: :ok
  def play(source_unit, effect, target \\ :area)

  def play({_unit_type, unit_id} = source_unit, effect, target) do
    case resolve_effect_id(effect) do
      nil ->
        Logger.warning("SpecialEffect: unknown effect #{inspect(effect)}, skipping")
        :ok

      effect_id ->
        packet = %SpecialEffectMsg{source_id: unit_id, effect_id: effect_id}
        dispatch(source_unit, packet, target)
    end
  end

  @spec resolve_effect_id(atom() | integer()) :: integer() | nil
  defp resolve_effect_id(effect_id) when is_integer(effect_id), do: effect_id
  defp resolve_effect_id(effect_atom) when is_atom(effect_atom), do: EffectId.id(effect_atom)

  defp dispatch({:player, unit_id}, packet, :self) do
    Broadcast.to_player(unit_id, packet)
  end

  defp dispatch(_source_unit, packet, {:player, char_id}) do
    Broadcast.to_player(char_id, packet)
  end

  defp dispatch({:npc, gid}, packet, :area) do
    with {:ok, {_, %{map: map}}} when is_binary(map) <- NpcRegistry.module_for_unit(gid) do
      Owner.call(map, __MODULE__, :npc_area, [gid, packet], kind: :write)
    end

    :ok
  end

  defp dispatch({unit_type, unit_id}, packet, :area) do
    case SpatialIndex.get_unit_position(unit_type, unit_id) do
      {:ok, {x, y, map_name}} ->
        Broadcast.to_in_range(map_name, x, y, Config.view_range(), packet, [])

      {:error, :not_found} ->
        Logger.debug("SpecialEffect: unit #{inspect({unit_type, unit_id})} has no position")
        :ok
    end
  end

  @doc false
  @spec npc_area(integer(), SpecialEffectMsg.t()) :: :ok
  def npc_area(gid, packet) do
    with {:ok, {_, p}} <- NpcRegistry.module_for_unit(gid) do
      Broadcast.to_in_range(p.map, p.x, p.y, Config.view_range(), packet, [])
    end

    :ok
  end
end
