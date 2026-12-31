defmodule Aesir.ZoneServer.Gm.Commands.JailTime do
  @moduledoc "Reports only the issuer's current sentence."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.JailTerm
  alias Aesir.ZoneServer.Mmo.StatusStorage
  @impl true
  def name, do: "jailtime"
  @impl true
  def execute(_, %{game_state: player}) do
    entry = StatusStorage.get_status(:player, player.character_id, :sc_jailed)
    JailTerm.notice(entry && entry.val1, NaiveDateTime.utc_now())
  end
end
