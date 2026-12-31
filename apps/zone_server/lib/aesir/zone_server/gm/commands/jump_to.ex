defmodule Aesir.ZoneServer.Gm.Commands.JumpTo do
  @moduledoc "Moves the issuer to an online player's current position."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Movement
  alias Aesir.ZoneServer.Gm.Operation
  alias Aesir.ZoneServer.Unit.Player.Directory

  @impl true
  def name, do: "jumpto"
  @impl true
  def execute([], _), do: {:error, "Usage: @jumpto <player>"}

  def execute(args, %{game_state: player, issuer_group: group} = ctx) do
    target = Map.get(ctx, :raw_args, Enum.join(args, " "))
    id = player.character_id
    session = player.process_pid || self()

    Operation.start(ctx, name(), fn ->
      with {:ok, entry} <- Movement.resolve(target),
           {:ok, cell} <- Movement.destination(entry),
           {:ok, %{pid: ^session} = issuer} <- Directory.whereis(id),
           :moved <- Movement.move(:jump, issuer, group, cell) do
        {:ok, "Jumped to #{entry.name}."}
      else
        {:ok, _replacement} -> {:error, "Jump unconfirmed."}
        :unconfirmed -> {:error, "Jump unconfirmed."}
        {:error, reason} -> {:error, "Jump failed: #{reason}."}
      end
    end)
  end
end
