defmodule Aesir.ZoneServer.Gm.Dispatcher do
  @moduledoc """
  Parses a GM command line (a leading `@` is optional) and checks the caller's
  command block before lookup or authorization. A blocked command restores the
  client prefix before echoing the first word of the wire payload. An allowed
  command requires a grant from the caller's current account group. Replies are
  private `ChatNotice` messages: `INFO` on success or `ERROR` on failure. When a
  command returns `:ok`, it owns the reply and the dispatcher sends nothing.
  """

  require Logger

  alias Aesir.Commons.Auth
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Gm.Commands.MonsterIgnore
  alias Aesir.ZoneServer.Gm.Commands.Warp
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Mmo.StatusEffect.Permissions
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks

  # Registered commands keyed by their lowercase token.
  @commands %{
    "agitend" => Aesir.ZoneServer.Gm.Commands.AgitEnd,
    "agitstart" => Aesir.ZoneServer.Gm.Commands.AgitStart,
    "item" => Aesir.ZoneServer.Gm.Commands.Item,
    "zeny" => Aesir.ZoneServer.Gm.Commands.Zeny,
    "itembound" => Aesir.ZoneServer.Gm.Commands.ItemBound,
    "rentitem" => Aesir.ZoneServer.Gm.Commands.Rentitem,
    "warp" => Warp,
    "mapmove" => Warp,
    "job" => Aesir.ZoneServer.Gm.Commands.Job,
    "baselevelup" => Aesir.ZoneServer.Gm.Commands.BaseLevel,
    "joblevelup" => Aesir.ZoneServer.Gm.Commands.JobLevel,
    "resetskill" => Aesir.ZoneServer.Gm.Commands.ResetSkill,
    "giveallskills" => Aesir.ZoneServer.Gm.Commands.GiveAllSkills,
    "resetstat" => Aesir.ZoneServer.Gm.Commands.ResetStat,
    "raisemap" => Aesir.ZoneServer.Gm.Commands.RaiseMap,
    "recallall" => Aesir.ZoneServer.Gm.Commands.RecallAll,
    "mute" => Aesir.ZoneServer.Gm.Commands.Mute,
    "unmute" => Aesir.ZoneServer.Gm.Commands.Unmute,
    "jail" => Aesir.ZoneServer.Gm.Commands.Jail,
    "jailfor" => Aesir.ZoneServer.Gm.Commands.JailFor,
    "jailtime" => Aesir.ZoneServer.Gm.Commands.JailTime,
    "unjail" => Aesir.ZoneServer.Gm.Commands.Unjail,
    "discharge" => Aesir.ZoneServer.Gm.Commands.Unjail,
    "recall" => Aesir.ZoneServer.Gm.Commands.Recall,
    "jumpto" => Aesir.ZoneServer.Gm.Commands.JumpTo,
    "goto" => Aesir.ZoneServer.Gm.Commands.JumpTo,
    "warpto" => Aesir.ZoneServer.Gm.Commands.JumpTo,
    "killmonster" => Aesir.ZoneServer.Gm.Commands.KillMonster,
    "killmonster2" => Aesir.ZoneServer.Gm.Commands.KillMonster2,
    "monster" => Aesir.ZoneServer.Gm.Commands.Monster,
    "localbroadcast" => Aesir.ZoneServer.Gm.Commands.LocalBroadcast,
    "mapannounce" => Aesir.ZoneServer.Gm.Commands.LocalBroadcast,
    "broadcast" => Aesir.ZoneServer.Gm.Commands.Broadcast,
    "repairall" => Aesir.ZoneServer.Gm.Commands.RepairAll,
    "mount" => Aesir.ZoneServer.Gm.Commands.Mount,
    "pvpon" => Aesir.ZoneServer.Gm.Commands.PvpOn,
    "pvpoff" => Aesir.ZoneServer.Gm.Commands.PvpOff,
    "showdelay" => Aesir.ZoneServer.Gm.Commands.ShowDelay,
    "monsterignore" => MonsterIgnore,
    "battleignore" => MonsterIgnore
  }

  @spec dispatch(String.t(), Aesir.ZoneServer.Gm.Command.ctx()) :: :ok
  def dispatch(rest, ctx, commands \\ @commands) do
    line = rest |> String.trim_leading("@") |> String.trim_leading()

    {token, args} =
      case String.split(line) do
        [token | args] -> {token, args}
        [] -> {"", []}
      end

    with :ok <- allow_command(rest, ctx.game_state),
         {:ok, module} <- lookup(commands, String.downcase(token)),
         {:ok, group} <- membership(ctx.game_state.account_id) do
      tail = line |> String.replace_prefix(token, "") |> String.trim_leading()
      invoke(module, args, Map.put(ctx, :raw_args, tail), group)
    else
      {:error, _reason} = error -> reply(ctx, error)
    end
  end

  defp invoke(module, args, ctx, group) do
    ctx = Map.put(ctx, :issuer_group, group)
    name = module.name()
    scope = if function_exported?(module, :scope, 1), do: module.scope(args), else: :command
    allowed = Groups.allowed?(group, name, scope)
    request_id = if group.log_commands, do: inspect(make_ref())

    result =
      cond do
        not allowed ->
          {:error, "Insufficient permission"}

        group.log_commands ->
          module.execute(args, Map.merge(ctx, %{report_target: true, request_id: request_id}))

        true ->
          module.execute(args, ctx)
      end

    {reply, target_id} =
      case result do
        {:target, id, response} -> {response, id}
        response -> {response, nil}
      end

    if log_result?(group, name, reply) do
      Logger.info(%{
        event: :gm_command,
        request_id: request_id,
        account_id: ctx.game_state.account_id,
        character_id: ctx.game_state.character_id,
        group_id: group.id,
        command: name,
        scope: scope,
        target_id: target_id,
        outcome: outcome(allowed, reply)
      })
    end

    reply(ctx, reply)
  end

  defp log_result?(group, name, reply),
    do: group.log_commands or (name in ~w(jail jailfor unjail mute unmute) and reply != :ok)

  defp outcome(false, _), do: :denied
  defp outcome(true, {:error, _}), do: :error
  defp outcome(true, _), do: :accepted

  defp allow_command(rest, player) do
    if ActionBlocks.blocked?(player, :commands) or
         Permissions.manner_blocks?(player.character_id, :command) do
      case String.split(rest) do
        [word | _] -> {:error, "@#{word} failed."}
        [] -> :ok
      end
    else
      :ok
    end
  end

  defp lookup(commands, token) do
    case Map.fetch(commands, token) do
      {:ok, module} -> {:ok, module}
      :error -> {:error, "Unknown command"}
    end
  end

  defp membership(id) do
    with true <- is_integer(id),
         %{group_id: group_id} <- Auth.get_account(id),
         {:ok, group} <- Groups.fetch(group_id) do
      {:ok, group}
    else
      _ -> {:error, "Insufficient permission"}
    end
  end

  defp reply(_ctx, :ok), do: :ok

  defp reply(ctx, {:ok, text}),
    do: MessageRouter.send_to(ctx.connection_pid, %ChatNotice{kind: :INFO, text: text})

  defp reply(ctx, {:error, text}),
    do: MessageRouter.send_to(ctx.connection_pid, %ChatNotice{kind: :ERROR, text: text})
end
