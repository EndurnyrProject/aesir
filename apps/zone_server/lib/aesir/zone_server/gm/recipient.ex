defmodule Aesir.ZoneServer.Gm.Recipient do
  @moduledoc "Resolves an authorized reward's recipient once for delivery and logging."

  alias Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Unit.Player.Directory

  @doc """
  Uses the issuer only for an omitted target. Zeny accepts names, items also accept IDs.
  The target may be on any node; a name can be cut short while only one player matches.
  """
  @spec deliver(Command.ctx(), [String.t()], :name | :name_or_id, (pid(), String.t() ->
                                                                     Command.reply())) ::
          Command.result()
  def deliver(ctx, args, mode, grant) do
    with {:ok, id, pid, name} <- resolve(ctx, args, mode) do
      result = grant.(pid, name)
      if ctx[:report_target], do: {:target, id, result}, else: result
    end
  end

  defp resolve(ctx, [], _mode),
    do: {:ok, ctx.game_state.character_id, self(), ctx.game_state.character_name}

  defp resolve(_ctx, args, mode) do
    case args |> Enum.join(" ") |> find(mode) do
      {:ok, player} -> {:ok, player.char_id, player.pid, player.name}
      {:error, _reason} -> {:error, "Player not online"}
    end
  end

  defp find(target, :name_or_id) do
    case Integer.parse(target) do
      {id, ""} -> Directory.whereis(id)
      _ -> find(target, :name)
    end
  end

  defp find(target, :name), do: Directory.by_name_prefix(target)
end
