defmodule Aesir.ZoneServer.Mmo.Skills.Guild.Recall do
  @moduledoc """
  Shared recall logic for the guild Urgent Call skills.

  The GvG ground check runs before the cast starts (the caster's map
  restrictions); `validate_master/1` is the cast-begin check, which drops the
  cast silently when the caster is not his guild's master. The effect needs
  only the caster's guild.

  `summon_members/4` shows the skill once on a caster whose guild exists, then
  walks the guild's member list in slot order and warps each
  online, living member other than the caster whose map allows warping out
  (no `nowarp`, or GvG ground) and whose job may enter the caster's map next to
  the caster, until `max_calls` members
  were warped. A member's destination is the ring cell of its slot (slot
  modulo 9, so skipped and empty slots still advance the ring), or the
  caster's own cell when that ring cell is not walkable. Every warp is an async
  cast to the member's own session, and each one sent counts toward
  `max_calls`, whatever becomes of it.

  A member's session can live on another zone node. Those members are judged
  there before the walk (`summonable_here/2`), one call per node the directory
  names, and a member that had already moved on is followed to where it went.
  A member that leaves this node before its turn is followed the same way. All
  of it shares one second: the members of a node that fails, or does not answer
  in time, are skipped, and the others are still called.
  """

  require Logger

  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GuildCooldown
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @ring [{-1, 0}, {1, 0}, {0, 1}, {0, -1}, {-1, 1}, {1, -1}, {-1, -1}, {1, 1}, {0, 0}]
  @remote_timeout 1_000

  @typedoc "Whether a member may be called: its session, a refusal, or no player here."
  @type verdict :: {:ok, pid()} | :ineligible | :not_here

  @doc """
  Drops the cast silently (`:guild_skill_unavailable`) when the caster is not
  his guild's master.
  """
  @spec validate_master(PlayerState.t()) :: :ok | {:error, :guild_skill_unavailable}
  def validate_master(%PlayerState{guild_id: guild_id}) when guild_id in [nil, 0],
    do: {:error, :guild_skill_unavailable}

  def validate_master(%PlayerState{guild_id: guild_id, character_id: char_id}) do
    case GuildManager.get(guild_id) do
      {:ok, %{master_char_id: ^char_id}} -> :ok
      _not_master_or_missing -> {:error, :guild_skill_unavailable}
    end
  end

  @doc """
  Shows the skill on the caster, then warps up to `max_calls` online guild
  members (`:all` = no cap) next to it. Does nothing, effect included, for a
  caster whose guild does not exist.
  """
  @spec summon_members(PlayerState.t(), pos_integer(), Definition.t(), pos_integer() | :all) ::
          :ok
  def summon_members(%PlayerState{} = caster, level, definition, max_calls) do
    with {:ok, guild} <- fetch_guild(caster) do
      Effect.show(caster, :self, level, definition)
      summon_guild(guild, caster, max_calls)
    end

    :ok
  end

  defp summon_guild(guild, %PlayerState{character_id: caster_id}, max_calls) do
    with {:ok, {x, y, map_name}} <- SpatialIndex.get_unit_position(:player, caster_id) do
      members = guild |> GuildState.members_by_slot() |> Enum.reject(&(&1.char_id == caster_id))
      deadline = {:abs, System.monotonic_time(:millisecond) + @remote_timeout}
      remote = members |> Enum.map(& &1.char_id) |> judge_remote(map_name, deadline)
      verdict = &verdict(&1, remote, map_name, deadline)

      Enum.reduce_while(members, 0, &summon_next(&1, &2, verdict, max_calls, {map_name, x, y}))
    end
  end

  defp summon_next(member, called, verdict, max_calls, {map_name, x, y}) do
    cond do
      capped?(called, max_calls) -> {:halt, called}
      summon(member, verdict, map_name, x, y) -> {:cont, called + 1}
      true -> {:cont, called}
    end
  end

  @doc """
  Judges the members whose session lives on this node for a call to `map_name`,
  from their shared views; no session is called.
  """
  @spec summonable_here([pos_integer()], String.t()) :: %{optional(pos_integer()) => verdict()}
  def summonable_here(char_ids, map_name), do: Map.new(char_ids, &{&1, judge(&1, map_name)})

  defp judge(char_id, map_name) do
    case UnitRegistry.get_unit(:player, char_id) do
      {:ok, {_module, %PlayerState{} = member, pid}} ->
        if summonable?(member, map_name), do: {:ok, pid}, else: :ineligible

      {:error, :not_found} ->
        :not_here
    end
  end

  # The verdicts of the members listed on another node, `:not_here` for the ones
  # nobody answered for.
  defp judge_remote(char_ids, map_name, deadline) do
    batches = by_candidate_node(char_ids)
    unanswered = for {_peer, ids} <- batches, id <- ids, into: %{}, do: {id, :not_here}

    batches
    |> Enum.reduce(:erpc.reqids_new(), fn {peer, ids}, requests ->
      args = [ids, map_name]
      :erpc.send_request(peer, __MODULE__, :summonable_here, args, {:batch, ids}, requests)
    end)
    |> collect(unanswered, map_name, deadline)
  end

  defp by_candidate_node(char_ids) do
    located =
      for id <- char_ids,
          not UnitRegistry.unit_exists?(:player, id),
          {:ok, %{pid: pid}} <- [Directory.whereis(id)],
          do: {node(pid), id}

    Enum.group_by(located, &elem(&1, 0), &elem(&1, 1))
  end

  defp collect(requests, verdicts, map_name, deadline) do
    case next_answer(requests, deadline) do
      {{_kind, ids}, {:error, reason}, requests} ->
        log_failure(ids, reason)
        collect(requests, verdicts, map_name, deadline)

      {{:moved, _ids}, {:ok, judged}, requests} ->
        collect(requests, Map.merge(verdicts, judged), map_name, deadline)

      {{:batch, _ids}, judged, requests} ->
        judged
        |> Enum.reduce(requests, &follow_moved(&1, &2, map_name))
        |> collect(Map.merge(verdicts, judged), map_name, deadline)

      :done ->
        verdicts
    end
  end

  defp follow_moved({char_id, :not_here}, requests, map_name) do
    args = [char_id, __MODULE__, :summonable_here, [[char_id], map_name]]
    :erpc.send_request(node(), Directory, :on_node, args, {:moved, [char_id]}, requests)
  end

  defp follow_moved(_judged, requests, _map_name), do: requests

  # Answers come in any order, and a failed one costs only its own members. The
  # deadline abandons what is still out, so a late answer never reaches the
  # caster's session.
  defp next_answer(requests, deadline) do
    case :erpc.receive_response(requests, deadline, true) do
      {answer, label, requests} -> {label, answer, requests}
      :no_request -> :done
    end
  catch
    :error, {:erpc, :timeout} -> :done
    _class, {reason, label, requests} -> {label, {:error, reason}, requests}
  end

  defp log_failure(_char_ids, :not_online), do: :ok

  defp log_failure(char_ids, reason) do
    Logger.warning("Guild recall skips members #{Enum.join(char_ids, ", ")}: #{inspect(reason)}")
  end

  # A member on this node is judged only now, at its turn, and followed if it
  # left since the batches were sent.
  defp verdict(char_id, remote, map_name, deadline) do
    case remote do
      %{^char_id => :not_here} -> judge(char_id, map_name)
      %{^char_id => verdict} -> verdict
      _listed_here_or_offline -> judge_or_follow(char_id, map_name, deadline)
    end
  end

  defp judge_or_follow(char_id, map_name, deadline) do
    with :not_here <- judge(char_id, map_name) do
      {char_id, :not_here}
      |> follow_moved(:erpc.reqids_new(), map_name)
      |> collect(%{}, map_name, deadline)
      |> Map.get(char_id, :not_here)
    end
  end

  @doc """
  Arms the cooldowns of an Urgent Call's effect (`GuildCooldown.rearm/4`),
  which runs only for a caster whose guild exists.
  """
  @spec rearm_cooldowns(PlayerState.t(), pos_integer(), Definition.t(), integer()) ::
          PlayerState.t()
  def rearm_cooldowns(caster, level, definition, now) do
    case fetch_guild(caster) do
      {:ok, _guild} -> GuildCooldown.rearm(caster, definition, level, now)
      :error -> caster
    end
  end

  defp fetch_guild(%PlayerState{guild_id: guild_id}) when guild_id in [nil, 0], do: :error

  defp fetch_guild(%PlayerState{guild_id: guild_id}) do
    case GuildManager.get(guild_id) do
      {:ok, guild} -> {:ok, guild}
      {:error, :not_found} -> :error
    end
  end

  defp capped?(_called, :all), do: false
  defp capped?(called, max_calls), do: called >= max_calls

  defp summon(%{char_id: char_id, slot: slot}, verdict, map_name, x, y) do
    case verdict.(char_id) do
      {:ok, pid} ->
        {dx, dy} = ring_cell(map_name, x, y, slot)
        PlayerSession.warp(pid, map_name, x + dx, y + dy)
        true

      _ineligible_or_offline ->
        false
    end
  end

  defp summonable?(%PlayerState{action_state: :dead}, _destination), do: false

  # A member may be called out of a map that forbids warping only when it is
  # GvG ground, War of Emperium TE included.
  defp summonable?(%PlayerState{map_name: map_name} = member, destination),
    do:
      (not MapFlags.get(map_name, :nowarp) or MapFlags.gvg2?(map_name)) and
        PortalAccess.allowed?(member, destination)

  defp ring_cell(map_name, x, y, slot) do
    {dx, dy} = Enum.at(@ring, rem(slot, length(@ring)))
    if Cell.traversable?(map_name, x + dx, y + dy), do: {dx, dy}, else: {0, 0}
  end
end
