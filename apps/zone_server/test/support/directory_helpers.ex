defmodule Aesir.ZoneServer.DirectoryHelpers do
  @moduledoc "Receives directed events in a test without a player session."
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @doc "Registers the calling test as the recipient for a character."
  @spec receive_as(pos_integer()) :: :ok
  def receive_as(id) do
    player = %PlayerState{character_id: id, account_id: id, character_name: "Receiver#{id}"}
    {:ok, _entry} = Directory.register(player)
    :ok
  end
end
