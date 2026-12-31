defmodule Aesir.ZoneServer.Gm.Commands.LocalBroadcast do
  @moduledoc "Announces literal text on the issuer's map under their character name."
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Announcement

  @impl true
  def name, do: "localbroadcast"

  @impl true
  def execute([], _ctx), do: {:error, "Usage: @mapannounce <message>"}

  def execute(args, %{game_state: player} = ctx) do
    Announcement.to_map(player.map_name, %{
      source_name: player.character_name,
      text: Map.get_lazy(ctx, :raw_args, fn -> Enum.join(args, " ") end),
      color: 0,
      style: :CENTER
    })

    {:ok, "Announcement sent."}
  end
end
