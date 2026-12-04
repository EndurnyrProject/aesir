defmodule Aesir.ZoneServer.Mmo.StatusEffect.Upkeep do
  @moduledoc """
  The SP upkeep a ticking status (Hiding, Cloaking, Chase Walk, a performance)
  charges its player holder.

  The tick sends the charge to the holder's session (`charge/3`) and carries on
  without waiting, so a slow session never holds up the shared status tick. The
  session settles it (`settle/5`) against the generation that charged it.
  """
  alias Aesir.ZoneServer.Mmo.StatusEffect.Notifications
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEffect.Removal
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typedoc """
  How a charge settled: paid with the SP left, unpaid (the status ended), or
  stale (the generation that charged it is gone, so it charged nothing).
  """
  @type outcome :: {:paid, non_neg_integer()} | :unpaid | :stale

  @doc """
  Sends `instance`'s upkeep of `cost` SP to its player holder's session,
  fire-and-forget. Returns `{:error, :not_found}` when the holder has no
  session.
  """
  @spec charge({:player, integer()}, StatusEntry.t(), pos_integer()) ::
          :ok | {:error, :not_found}
  def charge({:player, player_id}, %StatusEntry{type: status_id, generation: generation}, cost) do
    case UnitRegistry.get_unit(:player, player_id) do
      {:ok, {_module, _state, pid}} when is_pid(pid) ->
        PlayerSession.pay_status_upkeep(pid, status_id, generation, cost)

      _missing ->
        {:error, :not_found}
    end
  end

  @doc """
  Settles a charge of `cost` in the holder's session, holding `sp`. The caller
  commits the SP left of a `{:paid, sp_left}` outcome.

  Only the `generation` that charged it pays. A holder short of the whole cost
  keeps its SP and the status ends, the session notified to refresh as an
  expiry does; a paid charge runs the status's `after_upkeep/3`, which may end
  it too.
  """
  @spec settle(integer(), atom(), pos_integer(), pos_integer(), non_neg_integer()) :: outcome()
  def settle(player_id, status_id, generation, cost, sp) do
    case StatusStorage.get_status(:player, player_id, status_id) do
      %StatusEntry{generation: ^generation} = entry when sp >= cost ->
        after_paid(player_id, entry, sp - cost)
        {:paid, sp - cost}

      %StatusEntry{generation: ^generation} ->
        end_generation(player_id, status_id, generation)
        :unpaid

      _gone_or_replaced ->
        :stale
    end
  end

  defp after_paid(player_id, %StatusEntry{type: status_id} = entry, sp_left) do
    %{module: module} = Registry.get_definition(status_id)

    case module.after_upkeep({:player, player_id}, entry, sp_left) do
      :ok -> :ok
      :remove -> end_generation(player_id, status_id, entry.generation)
    end
  end

  defp end_generation(player_id, status_id, generation) do
    events = Removal.end_generation_events(:player, player_id, status_id, generation)
    Notifications.maybe_refresh_owner(:player, player_id, events, owner_refresh: :notify)
  end
end
