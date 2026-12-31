defmodule Aesir.ZoneServer.Gm.Sanctions do
  @moduledoc "Routes one staff operation to a pinned online registration, never to a later login."
  require Logger
  alias Aesir.Commons.Auth
  alias Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Gm.Operation
  alias Aesir.ZoneServer.Unit.Player.Directory

  @type action :: :jail | :unjail | {:jailfor, integer()} | {:mute, integer()} | :unmute

  @doc "Separate the first argument without collapsing spaces inside the character name."
  @spec split([String.t()], Command.ctx()) :: [String.t()]
  def split(args, ctx),
    do: String.split(Map.get(ctx, :raw_args, Enum.join(args, " ")), ~r/\s+/, parts: 2, trim: true)

  @doc "Schedule one lookup and one call. A timeout is not permission to retry."
  @spec start(Command.ctx(), String.t(), action()) :: :ok | {:error, String.t()}
  def start(ctx, name, action) do
    issuer = ctx.game_state.account_id
    command = command(action)

    audit = %{
      event: :gm_sanction,
      account_id: issuer,
      character_id: ctx.game_state.character_id,
      command: command,
      adjustment: adjustment(action),
      request_id: Map.get(ctx, :request_id)
    }

    work = fn -> run(name, issuer, action, audit) end

    if byte_size(name) in 1..23 do
      case Operation.start(ctx, command, work) do
        :ok ->
          :ok

        error ->
          audit(audit, :schedule_failed)
          error
      end
    else
      audit(audit, :invalid_name)
      {:error, "Provide a full character name (1-23 bytes)."}
    end
  end

  defp run(name, issuer, action, audit) do
    case Directory.unique_login(name) do
      {:ok, target} ->
        result = deliver(target, issuer, action)

        audit(
          Map.merge(audit, %{target_id: target.char_id, target_account_id: target.account_id}),
          result
        )

        reply(result, target.name)

      {:error, reason} ->
        audit(audit, reason)
        {:error, "Character not uniquely online."}
    end
  end

  defp deliver(target, issuer, action) do
    GenServer.call(target.pid, {:gm_sanction, target, issuer, action}, 5000)
  catch
    :exit, _ -> :unconfirmed
  end

  defp audit(fields, outcome), do: Logger.info(Map.put(fields, :outcome, outcome))
  defp adjustment({_, value}), do: value
  defp adjustment(_), do: nil
  defp command({name, _}), do: Atom.to_string(name)
  defp command(name), do: Atom.to_string(name)

  @doc "Check both current memberships in the owner immediately before mutation."
  @spec authorize(integer(), integer(), action()) :: :ok | {:error, atom()}
  def authorize(issuer, target, action) do
    with %{group_id: a} <- Auth.get_account(issuer),
         {:ok, staff} <- Groups.fetch(a),
         %{group_id: b} <- Auth.get_account(target),
         {:ok, subject} <- Groups.fetch(b) do
      cond do
        not Groups.allowed?(staff, command(action), :command) -> {:error, :denied}
        subject.level > staff.level -> {:error, :higher_rank}
        true -> :ok
      end
    else
      _ -> {:error, :unknown_rank}
    end
  end

  defp reply(:unconfirmed, _), do: {:error, "Sanction outcome unknown."}
  defp reply({:error, reason}, _), do: {:error, "Sanction refused: #{reason}."}
  defp reply(result, name), do: {:ok, "#{name}: #{notice(result)}"}

  @doc "Describe the status separately from movement."
  @spec notice(tuple()) :: String.t()
  def notice({:ok, 0}), do: "Mute cleared."
  def notice({:ok, debt}), do: "Muted for #{-debt} minute(s)."

  def notice({:ok, minutes, move}) do
    change =
      case minutes do
        0 -> "Released from jail."
        2_147_483_647 -> "Jailed indefinitely."
        n -> "Jailed for #{n} minute(s)."
      end

    case move do
      {:failed, reason} -> change <> " Move failed: #{reason}."
      :redirected -> change <> " Redirect issued; arrival unconfirmed."
      :moved -> change <> " Moved."
      :unchanged -> change
    end
  end
end
