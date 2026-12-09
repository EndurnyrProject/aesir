defmodule Aesir.ZoneServer.Unit.Facing do
  @moduledoc """
  Turns another unit to face a direction, through the session that owns it.

  A player or a monster takes the turn in its own session, unless it warped,
  teleported within its map or died since the request (the map and
  `deferred_epoch` read here). A homunculus takes it in its owner's session
  while it lives. A skill unit has no facing.
  """

  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Asks the unit's own session to turn it to `dir` (0..7, north first, counter-clockwise)."
  @spec request_turn(Ref.t(), 0..7) :: :ok
  def request_turn({unit_type, unit_id}, dir) when unit_type in [:player, :mob] do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, %{map_name: map_name, deferred_epoch: epoch}, pid}} when is_pid(pid) ->
        GenServer.cast(pid, {:movement, {:turn, {map_name, epoch}, dir}})

      _unavailable ->
        :ok
    end
  end

  def request_turn({:homunculus, gid}, dir) do
    case UnitRegistry.get_unit(:homunculus, gid) do
      {:ok, {_module, _state, owner_pid}} when is_pid(owner_pid) ->
        PlayerSession.turn_homunculus(owner_pid, gid, dir)

      _unavailable ->
        :ok
    end
  end

  def request_turn(_unit_ref, _dir), do: :ok
end
