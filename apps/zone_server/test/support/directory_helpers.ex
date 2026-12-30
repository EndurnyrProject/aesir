defmodule Aesir.ZoneServer.DirectoryHelpers do
  @moduledoc "Puts players in the cluster directory of a test without a player session."
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Registers the calling test as the recipient for a character."
  @spec receive_as(pos_integer()) :: :ok
  def receive_as(id) do
    player = %PlayerState{character_id: id, account_id: id, character_name: "Receiver#{id}"}
    {:ok, _entry} = Directory.register(player)
    :ok
  end

  @doc """
  Registers `player` as online with `pid` for its session: a cluster identity,
  gone with `pid`, and a row in this node's registry.
  """
  @spec register_player(PlayerState.t(), pid()) :: :ok
  def register_player(%PlayerState{character_id: id} = player, pid) do
    {:ok, entry} = Directory.register(player)
    {:ok, identity} = Directory.whereis(id)
    :ok = Entry.rebind(entry, %{identity | pid: pid}, pid)
    UnitRegistry.register_player(player, pid)
  end
end
