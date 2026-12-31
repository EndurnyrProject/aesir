defmodule Aesir.ZoneServer.Unit.Player.Handoff do
  @moduledoc """
  The move of a player to a map another zone node runs.

  `prepare/3` runs before the player leaves its map: it finds the destination
  zone and issues the token the client enters it with. A refusal leaves the
  player where it stands. `begin/1` runs after the departure: it redirects the
  client and lets its connection go. A prepared move has no `began_at`; one
  whose client was redirected has (`redirected?/1`).

  From then on the session has no client. It stays the only writer of the
  character and handles every message as usual, except that

    * what it sends the client waits in `outbox`, oldest first, for the
      session on the other node (`send_frame/2`);
    * warps wait in `deferred`, oldest first, and happen after the arrival
      (`defer_warp/2`);
    * input the old connection had already forwarded is dropped.

  The client has 30 s to arrive, as in the reference. After that, or when the
  account or the character logs in again, the session logs out as a
  disconnected one does, from the map the move put it on, and `abandon/1` makes
  the token useless.
  """

  use TypedStruct

  require Logger

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.Network.QuinnetCodec
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.ZoneServerInfo
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit, as: HomunculusCommit
  alias Aesir.ZoneServer.Unit.Pet.StateCommit, as: PetCommit
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryStaging
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Relay
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.Vending.Registry, as: Shops
  alias Aesir.ZoneServer.Unit.WorldId

  @arrival_ms 30_000

  @typedoc "Where the client goes and the single-use token it enters with."
  @type ticket :: %{
          node: node(),
          ip: String.t(),
          port: non_neg_integer(),
          token: binary(),
          map: String.t()
        }

  @typedoc """
  How a move ended: the arrival confirmed, the client's time ran out, the account
  was kicked, another login took the character, or anything else went wrong first.
  """
  @type outcome :: :confirmed | :deadline | :kicked | :taken_over | :failed

  @typedoc "A message for the client: its channel, and its envelope tag with the message."
  @type frame :: {QuinnetCodec.channel(), {atom(), struct()}}

  typedstruct do
    # `nil` once the move was abandoned.
    field :ticket, ticket()
    # The destination's flags as its node had them at `prepare/3`.
    field :flags, %{MapFlags.flag() => boolean()}, default: %{}
    # Monotonic ms of this node, for how long the move took.
    field :began_at, integer()
    field :deadline, reference()
    field :waiting, GenServer.from()
    field :outbox, [frame()], default: []
    field :deferred, [term()], default: []
  end

  defmodule Export do
    @moduledoc "The move as handed over, still in the source node's time."
    use TypedStruct

    alias Aesir.ZoneServer.Unit.Player.Handoff

    typedstruct enforce: true do
      field :session, SessionState.t()
      field :statuses, [StatusStorage.unit_export()]
      field :timers, [SessionTimers.pending()]
      field :outbox, [Handoff.frame()]
      field :deferred, [term()]
      field :shop, Shops.shop() | nil
      field :source, pid()
    end
  end

  @doc "Pulls once from the session named by the consumed zone token."
  @spec request(SessionManager.handoff(), pid()) :: {:ok, Export.t()} | {:error, :handoff_failed}
  def request(%{from: source, map: map}, target) when target == self() do
    case GenServer.call(source, {:handoff_export, self()}, @arrival_ms) do
      {:ok, %Export{source: ^source, session: %{game_state: %{map_name: ^map}}}} = reply -> reply
      _ -> {:error, :handoff_failed}
    end
  catch
    :exit, _reason -> {:error, :handoff_failed}
  end

  def request(_meta, _target), do: {:error, :handoff_failed}

  @doc """
  Installs a rebased export and confirms only once the destination work is complete.

  At `deadline`, in monotonic ms, it no longer confirms: whoever waited for the
  arrival has given up. That failure, like any other, undoes the local work and
  leaves the character to the source, which saves it.
  """
  @spec import(Export.t(), pid(), integer()) :: SessionState.t()
  def import(%Export{session: session} = export, connection, deadline) do
    player = PlayerState.set_process_pid(session.game_state, self())
    entry = arrival_entry(session.directory_entry, player)

    try do
      state = restore_watches(session, player, entry, connection)
      UnitRegistry.register_player(player, self())
      old = companions(state)
      install_companions(old, state, export, %{}, Keyword.values(old), deadline)
    catch
      kind, reason ->
        Shops.remove(player.character_id, self())
        StatusStorage.export_unit(:player, player.character_id)
        # The local row goes last: a login here finds an owner until the source has saved.
        give_back(entry, player, export.source)
        UnitRegistry.unregister_player(player.character_id, self())
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  defp give_back(entry, player, source) do
    Directory.rebind(entry, player, source)
  catch
    # Still queued there, ahead of the end of this session.
    :exit, {:timeout, _call} -> :ok
    :exit, _lost -> Directory.register(player, source)
  end

  defp arrival_entry(nil, player) do
    {:ok, entry} = Directory.register(player)
    entry
  end

  defp arrival_entry(entry, player) do
    owner = self()
    %{pid: ^owner} = Entry.value(entry)
    entry
  catch
    # Alive but stuck, it still keeps every other session out.
    :exit, {:timeout, _call} -> entry
    :exit, _lost -> arrival_entry(nil, player)
  end

  defp restore_watches(session, player, entry, connection) do
    %{
      session
      | game_state: player,
        connection_pid: connection,
        connection_monitor_ref: Process.monitor(connection),
        directory_entry: entry,
        directory_monitor_ref: Process.monitor(entry),
        interaction_lock: watch(session.interaction_lock),
        dialog_backups:
          Enum.map(session.dialog_backups, fn {lock, flag} -> {watch(lock), flag} end),
        npc_timer: watch(session.npc_timer),
        trade: watch(session.trade),
        warmth: watch(session.warmth),
        vending_purchase: watch(session.vending_purchase),
        handoff: nil
    }
  end

  defp install_companions([{type, gid} | rest], state, export, ids, old, deadline) do
    fresh = claim(type, old)

    try do
      state = replace_companion(state, type, %{Map.fetch!(state, type) | world_gid: fresh})
      companion = Map.fetch!(state, type)
      UnitRegistry.keep_detached(type, fresh, {companion.__struct__, companion, self()})
      install_companions(rest, state, export, Map.put(ids, gid, fresh), old, deadline)
    catch
      kind, reason ->
        StatusStorage.export_unit(type, fresh)
        UnitRegistry.release_unit_id(fresh, type)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  defp install_companions([], state, export, ids, _old, deadline) do
    player = state.game_state

    for unit <- export.statuses,
        do: unit |> StatusStorage.rekey_unit(ids) |> StatusStorage.import_unit()

    :ok = SessionTimers.import(export.timers)
    if export.shop, do: Shops.put(player.character_id, self(), export.shop)
    :ok = Broadcast.subscribe_mob_despawns(player.map_name)

    for {channel, payload} <- export.outbox,
        do: send(state.connection_pid, {:send, channel, payload})

    Enum.each(export.deferred, &GenServer.cast(self(), &1))
    state = WarpHandler.finish_arrival(state)
    :ok = hold_presence(player)
    if System.monotonic_time(:millisecond) >= deadline, do: exit(:arrival_expired)
    GenServer.cast(export.source, :handoff_confirmed)
    state
  end

  defp watch({pid, nil, gid}), do: {pid, Process.monitor(pid), gid}
  defp watch(%{npc_pid: pid} = slot) when is_pid(pid), do: %{slot | monitor: Process.monitor(pid)}
  defp watch(%{seller_pid: pid} = purchase), do: %{purchase | monitor: Process.monitor(pid)}
  defp watch(%{target: %{owner: pid}} = work), do: %{work | monitor: Process.monitor(pid)}
  defp watch(%{pid: pid} = trade), do: %{trade | monitor: Process.monitor(pid)}
  defp watch(other), do: other

  defp companions(state) do
    for {type, %{world_gid: gid}} <- [homunculus: state.homunculus, pet: state.pet],
        is_integer(gid),
        do: {type, gid}
  end

  defp replace_companion(state, :pet, pet), do: PetCommit.replace_detached(state, pet)

  defp replace_companion(state, :homunculus, hom),
    do: HomunculusCommit.replace_detached(state, %{hom | owner_session_pid: self()})

  defp claim(type, old) do
    {:ok, id} = WorldId.allocate(2..1_999_999, type)

    if id in old do
      try do
        claim(type, old)
      after
        UnitRegistry.release_unit_id(id, type)
      end
    else
      id
    end
  end

  @typep waiting ::
           {:noreply, SessionState.t()}
           | {:noreply, SessionState.t(), {:continue, :handoff_export}}

  @doc "Only the arriving session may pull a redirected, still live move."
  @spec pull(pid(), GenServer.from(), SessionState.t()) ::
          waiting() | {:reply, {:error, :handoff_failed}, SessionState.t()}
  def pull(
        target,
        {target, _} = from,
        %{
          handoff: %{waiting: nil, began_at: began, ticket: %{map: map, node: dest}},
          game_state: %{map_name: map}
        } = state
      )
      when not is_nil(began) and dest == node(target) and target != self() do
    after_combat({:noreply, put_in(state.handoff.waiting, from)})
  end

  def pull(_target, _from, state), do: {:reply, {:error, :handoff_failed}, state}

  @doc "Finish replay before the drain so even a failed write logs out the settled state."
  @spec after_combat({:noreply, SessionState.t()} | {:stop, term(), SessionState.t()}) ::
          waiting() | {:stop, term(), SessionState.t()}
  def after_combat(
        {:noreply, %{parked_swing: nil, handoff: %{waiting: from, ticket: ticket}} = state}
      )
      when not is_nil(from) and not is_nil(ticket) do
    if DelayedHit.pending?(),
      do: {:noreply, state},
      else: {:noreply, state, {:continue, :handoff_export}}
  end

  def after_combat(result), do: result

  @doc """
  Answers the single waiting caller and retires the writer in the same callback.
  A session that could not write everything stays the writer and logs out: its
  end answers the caller, once what was left is saved.
  """
  @spec complete(SessionState.t()) ::
          {:noreply, Relay.t()} | {:stop, :normal, SessionState.t()}
  def complete(%{handoff: %{waiting: {target, _} = from}} = state) do
    case export(put_in(state.handoff.waiting, nil), target) do
      {:error, state} ->
        {:stop, :normal, state}

      {export, relay} ->
        GenServer.reply(from, {:ok, export})
        {:noreply, relay}
    end
  end

  @doc """
  Drains the writer before giving up its rows and becoming a relay. When a staged
  inventory write fails, nothing is given up and the state keeps the writes still
  owed.
  """
  @spec export(SessionState.t(), pid()) :: {Export.t(), Relay.t()} | {:error, SessionState.t()}
  def export(state, target) do
    player = state.game_state
    id = player.character_id
    {map, x, y} = PlayerState.saved_point(player, flag_reader(state))
    {:ok, _} = CharacterPersistence.update_position(id, x, y, map)

    case InventoryStaging.drain_all(state.connection_pid, player) do
      {:ok, player} -> give_up(state, player, target)
      {:error, player} -> {:error, %{state | game_state: player}}
    end
  end

  @doc """
  Writes what a failed export left owed. A logout does it before it runs a script,
  which can write the same rows.
  """
  @spec write_owed(SessionState.t()) :: SessionState.t()
  def write_owed(state) do
    case InventoryStaging.drain_all(state.connection_pid, state.game_state) do
      {:ok, player} ->
        %{state | game_state: player}

      {:error, %{character_id: id, pending_inventory_persist: lost} = player} ->
        Logger.error("Player #{id} logs out without #{length(lost)} staged inventory writes")
        %{state | game_state: player}
    end
  end

  defp give_up(state, %{character_id: id} = player, target) do
    rebind(state.directory_entry, player, target)

    companions = companions(state)

    statuses =
      for {type, gid} <- [{:player, id} | companions], do: StatusStorage.export_unit(type, gid)

    SessionTimers.cancel(state.handoff.deadline)
    timers = SessionTimers.export()
    shop = Shops.take(id)
    release_local(player, companions, target)

    export = %Export{
      session: portable(state, player),
      source: self(),
      statuses: statuses,
      timers: timers,
      shop: shop,
      outbox: state.handoff.outbox,
      deferred: state.handoff.deferred
    }

    {export, Relay.new(target, export)}
  end

  defp rebind(entry, player, target) do
    Directory.rebind(entry, player, target)
  catch
    # The arriving session monitors the entry and replaces a lost one.
    :exit, _ -> :ok
  end

  defp release_local(%{character_id: id} = player, companions, target) do
    PubSub.unsubscribe_from_kicks(player.account_id)
    Broadcast.unsubscribe_mob_despawns(player.map_name)
    for {type, gid} <- companions, do: UnitRegistry.release_unit_id(gid, type)
    UnitRegistry.keep_exported(self(), player)
    UnitRegistry.mark_moved(id, target)
    UnitRegistry.unregister_player(id, self())
    Registry.unregister(Aesir.ZoneServer.ProcessRegistry, {:player_session, id})
  end

  defp portable(state, player) do
    %{
      state
      | game_state: %{player | process_pid: nil},
        connection_pid: nil,
        connection_monitor_ref: drop_monitor(state.connection_monitor_ref),
        directory_monitor_ref: drop_monitor(state.directory_monitor_ref),
        interaction_lock: unwatch(state.interaction_lock),
        dialog_backups:
          Enum.map(state.dialog_backups, fn {lock, flag} -> {unwatch(lock), flag} end),
        warmth: unwatch(state.warmth),
        vending_purchase: unwatch(state.vending_purchase),
        trade: unwatch(state.trade),
        npc_timer: unwatch(state.npc_timer),
        handoff: %__MODULE__{flags: state.handoff.flags, began_at: state.handoff.began_at}
    }
  end

  defp unwatch({pid, ref, gid}), do: {pid, drop_monitor(ref), gid}
  defp unwatch(%{monitor: ref} = work), do: %{work | monitor: drop_monitor(ref)}
  defp unwatch(other), do: other

  defp drop_monitor(nil), do: nil

  defp drop_monitor(ref) do
    Process.demonitor(ref, [:flush])
    nil
  end

  @doc "Whether the client of a session was sent to another node, so the session has none."
  defguard redirected?(state) when state.handoff.began_at != nil

  @doc """
  Gets the ticket for a move to `map`, which `node` runs. Without an online zone
  there, or without the account's session, nothing changes and the player stays.
  """
  @spec prepare(SessionState.t(), node(), String.t()) ::
          {:ok, SessionState.t()} | {:error, :map_unavailable}
  def prepare(%SessionState{game_state: player} = state, node, map) do
    with {:ok, zone} <- Cluster.online_zone(ServerInfo.cluster_id(), node),
         {:ok, token} <-
           SessionManager.issue_zone_token(player.account_id, player.character_id, %{
             from: self(),
             map: map
           }) do
      ip = zone.ip |> :inet.ntoa() |> to_string()
      ticket = %{node: node, ip: ip, port: zone.port, token: token, map: map}
      {:ok, %{state | handoff: %__MODULE__{ticket: ticket, flags: MapFlags.flags(map)}}}
    else
      {:error, reason} ->
        Logger.warning(
          "Player #{player.character_id} cannot move to #{map} on #{node}: #{reason}"
        )

        {:error, :map_unavailable}
    end
  end

  @doc """
  Sends the client of a prepared move to its destination and lets its connection
  go. This session then holds the account's presence, hears its kicks and gives
  the client 30 s to arrive.
  """
  @spec begin(SessionState.t()) :: SessionState.t()
  def begin(%SessionState{handoff: %__MODULE__{ticket: ticket, began_at: nil} = handoff} = state) do
    %{game_state: player, connection_pid: connection} = state
    began_at = System.monotonic_time(:millisecond)

    if hold_presence(player) != :ok,
      do: Logger.warning("Player #{player.character_id} changes node without its online presence")

    :ok = PubSub.subscribe_to_kicks(player.account_id)
    deadline = SessionTimers.send_after({:handoff, {:deadline, ticket.token}}, @arrival_ms)

    MessageRouter.send_to(connection, %ZoneServerInfo{
      char_id: player.character_id,
      map_name: ticket.map,
      ip: ticket.ip,
      port: ticket.port,
      auth_token: ticket.token
    })

    send(connection, :session_moved)
    Process.demonitor(state.connection_monitor_ref, [:flush])

    %{
      state
      | connection_pid: self(),
        connection_monitor_ref: nil,
        handoff: %{handoff | began_at: began_at, deadline: deadline}
    }
  end

  # The presence follows the session, as after a login: one that followed the
  # connection could end with it before the session keeps it for a combat logout.
  defp hold_presence(%PlayerState{character_id: id, account_id: account}) do
    case SessionManager.get_online_user(account) do
      {:ok, %{character_id: ^id} = user} ->
        SessionManager.rebind_online(account, %{user | server_node: node()}, self())

      _not_held ->
        {:error, :not_found}
    end
  end

  @doc """
  How the saves of a session read the flags of the map its player stands on. A
  destination can stop running while the player is on the way: its flags are then
  those it had at `prepare/3`, so the player is still saved.
  """
  @spec flag_reader(SessionState.t()) :: MapFlags.reader()
  def flag_reader(%{handoff: %__MODULE__{flags: known}}),
    do: fn map, flag -> map |> current_flags(known) |> Map.get(flag, false) end

  def flag_reader(_state), do: &MapFlags.get/2

  defp current_flags(map, known) do
    case Owner.call(map, MapFlags, :flags, [map], kind: :read, timeout: 1_000) do
      {:ok, flags} -> flags
      {:error, :map_unavailable} -> known
    end
  rescue
    # The node running the map is stopping: its tables are already gone.
    ArgumentError -> known
  end

  @doc "Sends `frame` to the session's client, or keeps it for the arrival when it has none."
  @spec send_frame(SessionState.t(), {:send, QuinnetCodec.channel(), {atom(), struct()}}) ::
          SessionState.t()
  def send_frame(state, {:send, channel, payload}) when redirected?(state),
    do: update_in(state.handoff.outbox, &(&1 ++ [{channel, payload}]))

  def send_frame(state, frame) do
    send(state.connection_pid, frame)
    state
  end

  @doc "Keeps a warp `request`, a message the session handles, for after the arrival."
  @spec defer_warp(SessionState.t(), term()) :: SessionState.t()
  def defer_warp(state, request) when redirected?(state),
    do: update_in(state.handoff.deferred, &(&1 ++ [request]))

  @doc """
  Gives up a move that is not completed, so its client can no longer arrive. A
  token issued since then is left alone. Without a move, or once it was given up
  for another `outcome`, it does nothing.
  """
  @spec abandon(SessionState.t(), outcome()) :: SessionState.t()
  def abandon(state, outcome \\ :failed)

  def abandon(%{handoff: %__MODULE__{ticket: %{token: token}} = handoff} = state, outcome) do
    %{account_id: account, character_id: id} = state.game_state
    _used_or_replaced = SessionManager.consume_zone_token(account, id, token)
    if redirected?(state), do: record_end(handoff, outcome)
    %{state | handoff: %{handoff | ticket: nil}}
  end

  def abandon(state, _outcome), do: state

  @doc """
  Records that a move ended with `outcome` and how long it took since its redirect.
  Called once for each move, on the node the player left: its clock timed the redirect.
  """
  @spec record_end(t(), outcome()) :: :ok
  def record_end(%__MODULE__{began_at: began_at}, outcome) do
    elapsed = System.monotonic_time(:millisecond) - began_at
    Metrics.record(:"aesir.handoff.duration", elapsed / 1000, %{outcome: to_string(outcome)})
  end
end
