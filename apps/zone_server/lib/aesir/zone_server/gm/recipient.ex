defmodule Aesir.ZoneServer.Gm.Recipient do
  @moduledoc "Resolves an authorized reward's recipient once for delivery and logging."

  alias Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Uses the issuer only for an omitted target. Zeny accepts names, items also accept IDs."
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
    target = Enum.join(args, " ")

    with id when is_integer(id) <- find(target, mode),
         {:ok, pid} <- UnitRegistry.get_player_pid(id),
         {:ok, name} <- UnitRegistry.get_player_name(id) do
      {:ok, id, pid, name}
    else
      _ -> {:error, "Player not online"}
    end
  end

  defp find(target, :name_or_id) do
    case Integer.parse(target) do
      {id, ""} -> id
      _ -> find(target, :name)
    end
  end

  defp find(target, :name) do
    target = String.downcase(target)

    Enum.find(UnitRegistry.list_players(), fn id ->
      case UnitRegistry.get_player_name(id) do
        {:ok, name} -> String.downcase(name) == target
        _ -> false
      end
    end)
  end
end
