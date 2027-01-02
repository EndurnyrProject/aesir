defmodule Aesir.ZoneServer.Mmo.Woe.Server do
  @moduledoc """
  Per-node GenServer owning the WoE agit lifecycle.

  A castle is repopulated as it is received: an unowned one has its map
  cleared, its PvE mob pack seeded and an Emperium raised; an owned one has
  its hired guardians raised. That happens once the maps finish initializing
  at boot and, for an unowned castle, when a disbanded guild releases it
  (`Config.woe_castle_release_ms/0` after the release).

  `start/0` arms every FE castle: it sends every player outside the owning
  guild to their save point and kills every mob but the guardians and the
  Emperium, sets the `gvg` mapflag and the siege flag, and raises the Emperium
  unless one still lives. `stop/0` disarms them: it clears `gvg` and the siege
  flag, kills an owned castle's Emperium (an unowned castle keeps its own, but
  outside the siege no castle Emperium can be struck, so an unowned castle
  cannot be conquered between sieges), and roll-calls the owners. Guardians
  and the mob pack are left as they are.

  Attributed mob-death lifecycle events claim a matching live Emperium during
  the siege. A break nobody's guild can claim raises the Emperium again at
  once; an eligible one conquers the castle: the conquest is persisted and
  announced, every guardian dies and every hired slot is freed, outsiders are
  sent out and the mob pack is killed as at a siege start, and the Emperium
  respawns after `Config.woe_emperium_respawn_ms/0`. The
  conquest is written to the activity log of the guild that took the castle
  and of the one that lost it, which also sends their members a fresh
  `GuildInfo`.

  The respawn timers live here so they outlive the dead Emperium. Re-arming a
  castle's timer cancels the previous one, and a stale timer fire never touches
  the current timer's bookkeeping.
  """

  use GenServer
  use TypedStruct

  require Logger

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Metrics
  alias Aesir.ZoneServer.Announcement
  alias Aesir.ZoneServer.Announcement.Flags
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Guild.Lifecycle, as: GuildLifecycle
  alias Aesir.ZoneServer.Guild.Manager
  alias Aesir.ZoneServer.Guild.State
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.Lifecycle, as: MapLifecycle
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb.Castle
  alias Aesir.ZoneServer.Mmo.Woe.CastleMobs
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Economy
  alias Aesir.ZoneServer.Mmo.Woe.Guardians
  alias Aesir.ZoneServer.Mmo.Woe.Persistence
  alias Aesir.ZoneServer.Mmo.Woe.Services
  alias Aesir.ZoneServer.Mmo.Woe.Treasure
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Lifecycle.Event
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @emperium_mob_id 1288
  @guild_approval_skill_id 10_000

  typedstruct do
    field :active?, boolean(), default: false
    field :respawn_timers, %{non_neg_integer() => {reference(), reference()}}, default: %{}
  end

  @doc "Starts the siege lifecycle server."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, Keyword.merge(opts, name: via_name()))
  end

  @doc """
  AgitStart: marks the agit running (`MapFlags.set_agit/1`), then arms every
  FE castle (idempotent).

  Sends outsiders out and kills every mob but the guardians and the Emperium,
  sets the `:gvg` mapflag, marks the castle under siege, and raises the
  Emperium (mob 1288) unless one still lives, recording its unit id, then
  broadcasts the WoE-begun message.
  """
  @spec start() :: :ok
  def start do
    GenServer.call(via_name(), :start_agit)
  end

  @doc """
  AgitEnd: marks the agit over, then disarms every FE castle (idempotent).

  Clears the `:gvg` mapflag and the siege flag, kills each owned castle's
  Emperium, cancels pending respawn timers, then broadcasts the WoE-ended
  message and an owners roll-call.
  """
  @spec stop() :: :ok
  def stop do
    GenServer.call(via_name(), :stop_agit)
  end

  @doc "Whether the agit window is currently active."
  @spec active?() :: boolean()
  def active? do
    GenServer.call(via_name(), :active?)
  end

  @doc "Registers per-node siege state and concurrent castle participation with the metrics reader."
  @spec observe_metrics() :: :ok
  def observe_metrics do
    if Metrics.enabled?() do
      Metrics.gauge(:"aesir.woe.active", &siege_status/0)
      Metrics.gauge(:"aesir.woe.participants", &participation/0)
    end

    :ok
  end

  defp siege_status, do: if(MapFlags.agit?(), do: 1, else: 0)

  defp participation do
    castles = if MapFlags.agit?(), do: local_castles(), else: []

    {accounts, guilds} =
      for castle <- castles,
          CastleStore.get(castle.id).siege_active?,
          id <- SpatialIndex.get_players_on_map(castle.map),
          {account, guild} <- [UnitRegistry.player_affiliation(id, castle.map)],
          reduce: {MapSet.new(), MapSet.new()} do
        {accounts, guilds} -> {MapSet.put(accounts, account), MapSet.put(guilds, guild)}
      end

    [
      {MapSet.size(accounts), %{kind: "accounts"}},
      {MapSet.size(MapSet.delete(guilds, 0)), %{kind: "guilds"}}
    ]
  end

  @impl true
  def init(:ok) do
    :ok = Lifecycle.subscribe()
    :ok = GuildLifecycle.subscribe()

    if Config.woe_castle_mobs_on_boot?() do
      :ok = MapLifecycle.subscribe()
    end

    {:ok, %__MODULE__{}}
  end

  @impl true
  def handle_call(:active?, _from, state) do
    {:reply, state.active?, state}
  end

  @impl true
  def handle_call(:start_agit, _from, state) do
    state =
      if state.active? do
        state
      else
        MapFlags.set_agit(true)
        arm_all_castles()
        announce_woe("WoE has begun")
        Metrics.record(:"aesir.woe.sieges", 1, %{event: "started"})
        %{state | active?: true}
      end

    {:reply, :ok, state}
  end

  @impl true
  def handle_call(:stop_agit, _from, state) do
    state =
      if state.active? do
        cancel_timers(state.respawn_timers)
        MapFlags.set_agit(false)
        disarm_all_castles()
        announce_woe("WoE has ended")
        announce_owners()
        Metrics.record(:"aesir.woe.sieges", 1, %{event: "ended"})
        %{state | active?: false, respawn_timers: %{}}
      else
        state
      end

    {:reply, :ok, state}
  end

  @impl true
  def handle_info(
        {:unit_lifecycle,
         %Event{unit_type: :mob, unit_id: unit_id, reason: :death, old_map: map_name} = event},
        state
      )
      when is_binary(map_name) do
    case Guardians.release(unit_id) do
      {:ok, {castle_id, slot}} ->
        Guardians.clear_slot(castle_id, slot)
        {:noreply, state}

      :error ->
        case CastleDb.by_map(map_name) do
          {:ok, castle} ->
            Treasure.release(unit_id)
            handle_emperium_break(castle, unit_id, event.kill_credit, state)

          :error ->
            {:noreply, state}
        end
    end
  end

  def handle_info(
        {:unit_lifecycle,
         %Event{unit_type: :mob, unit_id: unit_id, reason: :termination, old_map: map_name}},
        state
      )
      when is_binary(map_name) do
    if match?({:ok, _}, CastleDb.by_map(map_name)), do: Treasure.release(unit_id)

    {:noreply, state}
  end

  def handle_info({:unit_lifecycle, %Event{}}, state), do: {:noreply, state}

  def handle_info({:map_lifecycle, :initialized}, state) do
    unless state.active?, do: Enum.each(local_castles(), &receive_castle/1)

    {:noreply, state}
  end

  # A castle map that starts after boot: its unit died, or its node did.
  # During the siege it comes up under siege, and nobody is sent away.
  def handle_info({:map_lifecycle, {:started, map}}, state) do
    with {:ok, castle} <- CastleDb.by_map(map) do
      receive_castle(castle)
      if state.active?, do: open_siege(castle)
    end

    {:noreply, state}
  end

  def handle_info({:map_lifecycle, _event}, state), do: {:noreply, state}

  # The released castles are received together after one delay, in castle
  # order: one timer per castle could fire in either order within a millisecond.
  def handle_info({:guild_lifecycle, {:disbanded, guild_id}}, state) do
    released =
      local_castles()
      |> Enum.filter(&release_castle(&1, guild_id))
      |> Enum.map(& &1.id)

    if released != [],
      do:
        Process.send_after(self(), {:castles_released, released}, Config.woe_castle_release_ms())

    {:noreply, state}
  end

  def handle_info({:castles_released, castle_ids}, state) do
    # The delay is long enough for a castle's map to have left this node.
    Enum.each(castle_ids, fn castle_id ->
      with {:ok, castle} <- CastleDb.by_id(castle_id), true <- Owner.serves?(castle.map) do
        announce_woe("Guild Base [#{castle.name}] has been abandoned")
        receive_castle(castle)
      end
    end)

    {:noreply, state}
  end

  def handle_info({:respawn_emperium, castle_id, expected_epoch, token}, state) do
    case Map.fetch(state.respawn_timers, castle_id) do
      {:ok, {_ref, ^token}} ->
        timers = Map.delete(state.respawn_timers, castle_id)

        with true <- state.active? and CastleStore.get(castle_id).epoch == expected_epoch,
             {:ok, castle} <- CastleDb.by_id(castle_id) do
          ensure_emperium(castle)
        end

        {:noreply, %{state | respawn_timers: timers}}

      _ ->
        # A stale timer from a re-armed capture: the current timer for this
        # castle must stay in the map so stop/0 can cancel it.
        {:noreply, state}
    end
  end

  # The state of a castle lives on the node that runs its map: this server
  # acts on those castles only.
  @spec local_castles() :: [Castle.t()]
  defp local_castles, do: Enum.filter(CastleDb.all(), &Owner.serves?(&1.map))

  defp arm_all_castles do
    Enum.each(local_castles(), &arm_castle/1)
  end

  defp arm_castle(%Castle{id: id} = castle) do
    castle_state = CastleStore.get(id)
    respawn_guild(castle, castle_state.owner_guild_id, castle_state.epoch)
    open_siege(castle)
  end

  defp open_siege(%Castle{id: id, map: map} = castle) do
    MapFlags.set_runtime(map, :gvg, true)
    CastleStore.set_siege(id, true)
    ensure_emperium(castle)
  end

  defp disarm_all_castles do
    Enum.each(local_castles(), &disarm_castle/1)
  end

  # An unowned castle keeps its Emperium after the siege.
  defp disarm_castle(%Castle{id: id, map: map}) do
    MapFlags.clear_runtime(map, :gvg)

    if CastleStore.owner(id) do
      despawn_emperium(map, CastleStore.get(id).emperium_unit_id)
      CastleStore.set_emperium(id, nil)
    end

    CastleStore.set_siege(id, false)
  end

  # A castle as it is received: unowned, its whole map is cleared, the mob pack
  # seeded and the Emperium raised; owned, its hired guardians come alive.
  defp receive_castle(%Castle{id: id} = castle) do
    case CastleStore.owner(id) do
      nil ->
        CastleMobs.seed(castle)
        CastleStore.set_emperium(id, nil)
        ensure_emperium(castle)

      _owner ->
        Guardians.spawn_all(castle)
    end
  end

  # Sends every player outside `owner_guild_id` (all of them for an unowned
  # castle) to their save point and kills every mob but the castle's guardians
  # and Emperium.
  defp respawn_guild(castle, owner_guild_id, epoch) do
    queue_castle_ejections(castle, owner_guild_id, epoch)
    CastleMobs.clear(castle)
  end

  defp despawn_emperium(_map, nil), do: :ok

  defp despawn_emperium(map, unit_id) do
    case UnitRegistry.get_unit(:mob, unit_id) do
      {:ok, {_module, _mob, pid}} ->
        UnitRegistry.unregister_unit(:mob, unit_id)
        MobSupervisor.terminate_mob(map, pid)

      {:error, :not_found} ->
        :ok
    end
  end

  # Raises the castle's Emperium unless its recorded one still lives.
  defp ensure_emperium(%Castle{id: castle_id, map: map, emperium: {x, y}}) do
    with %{emperium_unit_id: nil} <- live_emperium(castle_id) do
      opts =
        Economy.emperium_summon_opts(CastleStore.economy(castle_id).defense, GameMode.mode())

      case Coordinator.summon_mob(map, @emperium_mob_id, x, y, opts) do
        {:ok, unit_id} ->
          CastleStore.set_emperium(castle_id, unit_id)

        {:error, reason} ->
          Logger.error(
            "Failed to summon Emperium for castle #{castle_id} on #{map}: #{inspect(reason)}"
          )
      end
    end

    :ok
  end

  defp live_emperium(castle_id) do
    castle_state = CastleStore.get(castle_id)

    with unit_id when is_integer(unit_id) <- castle_state.emperium_unit_id,
         {:ok, _unit} <- UnitRegistry.get_unit(:mob, unit_id) do
      castle_state
    else
      _gone -> %{castle_state | emperium_unit_id: nil}
    end
  end

  defp handle_emperium_break(castle, unit_id, kill_credit, state) do
    guild_id = eligible_conqueror(castle.id, kill_credit)
    previous_owner = CastleStore.owner(castle.id)

    case CastleStore.claim_break(castle.id, unit_id, guild_id) do
      {:ok, castle_state} ->
        outcome = if guild_id, do: "captured", else: "retained"
        Metrics.record(:"aesir.woe.emperium_breaks", 1, %{outcome: outcome})
        {:noreply, settle_break(castle, guild_id, previous_owner, castle_state, state)}

      {:error, _reason} ->
        {:noreply, state}
    end
  end

  # A break no guild can claim keeps the owner and raises the Emperium again at
  # once.
  defp settle_break(castle, nil, _previous_owner, _castle_state, state) do
    Logger.warning(
      "Emperium break for castle #{castle.id} claimed without eligible guild credit; ownership retained"
    )

    ensure_emperium(castle)
    state
  end

  defp settle_break(castle, guild_id, previous_owner, castle_state, state) do
    record_conquest(castle, guild_id)
    log_conquest(castle, guild_id, previous_owner)
    respawn_guild(castle, guild_id, castle_state.epoch)

    %{
      state
      | respawn_timers: arm_respawn_timer(state.respawn_timers, castle.id, castle_state.epoch)
    }
  end

  defp eligible_conqueror(castle_id, %{guild_id: guild_id})
       when is_integer(guild_id) and guild_id > 0 do
    with false <- CastleStore.owner(castle_id) == guild_id,
         {:ok, guild} <- Manager.get(guild_id),
         true <- State.skill_level(guild, @guild_approval_skill_id) > 0 do
      guild_id
    else
      _not_eligible -> nil
    end
  end

  defp eligible_conqueror(_castle_id, _kill_credit), do: nil

  defp record_conquest(%Castle{id: castle_id} = castle, guild_id) do
    Economy.apply_conquest_penalty(castle_id)
    Guardians.on_conquest(castle)
    Services.on_conquest(castle)
    Persistence.persist(castle_id, guild_id)
    announce_conquest(castle_id, guild_id)
  end

  defp log_conquest(%Castle{name: name}, guild_id, previous_owner),
    do: Persistence.persist_conquest_activity(name, guild_id, previous_owner)

  # The castle is announced abandoned and received as unowned a while later
  # (see the disband handler). Returns whether it was released.
  defp release_castle(%Castle{id: castle_id} = castle, guild_id) do
    case CastleStore.release(castle_id, guild_id) do
      :ok ->
        Guardians.despawn_all(castle)
        Services.on_release(castle)
        Persistence.persist_release(castle_id)
        true

      {:error, :not_owner} ->
        false
    end
  end

  defp queue_castle_ejections(%Castle{id: castle_id, map: map}, owner_guild_id, capture_epoch) do
    UnitRegistry.list_players()
    |> Enum.each(fn character_id ->
      case UnitRegistry.get_unit(:player, character_id) do
        {:ok, {PlayerState, %PlayerState{map_name: ^map, guild_id: guild_id}, pid}}
        when is_pid(pid) ->
          eject_outsider(pid, guild_id, owner_guild_id, {castle_id, map, capture_epoch})

        _other ->
          :ok
      end
    end)
  end

  defp eject_outsider(pid, guild_id, owner_guild_id, {castle_id, map, capture_epoch}) do
    if CastleStore.outsider?(guild_id, owner_guild_id),
      do: PlayerSession.eject_from_castle(pid, castle_id, map, capture_epoch),
      else: :ok
  end

  defp arm_respawn_timer(timers, castle_id, epoch) do
    case Map.fetch(timers, castle_id) do
      {:ok, {old_ref, _token}} -> Process.cancel_timer(old_ref)
      :error -> :ok
    end

    token = make_ref()

    ref =
      Process.send_after(
        self(),
        {:respawn_emperium, castle_id, epoch, token},
        Config.woe_emperium_respawn_ms()
      )

    Map.put(timers, castle_id, {ref, token})
  end

  defp cancel_timers(timers) do
    Enum.each(timers, fn {_castle_id, {ref, _token}} -> Process.cancel_timer(ref) end)
  end

  defp announce_conquest(castle_id, guild_id) do
    case CastleDb.by_id(castle_id) do
      {:ok, %Castle{name: name}} ->
        announce_woe("#{name} conquered by #{guild_name(guild_id)}")

      :error ->
        Logger.error("Conquest announced for unknown castle #{castle_id}")
    end
  end

  defp announce_owners do
    Enum.each(local_castles(), fn %Castle{id: id, name: name} ->
      owner_display =
        case CastleStore.owner(id) do
          nil -> "unoccupied"
          guild_id -> guild_name(guild_id)
        end

      announce_woe("#{name}: #{owner_display}")
    end)
  end

  defp guild_name(guild_id) do
    case Manager.get(guild_id) do
      {:ok, %State{name: name}} -> name
      {:error, :not_found} -> "Guild ##{guild_id}"
    end
  end

  defp announce_woe(text) do
    Announcement.to_all(announcement_opts(text))
  end

  defp announcement_opts(text) do
    {:ok, flag} = Flags.value("bc_woe")
    decoded = Flags.decode(flag, 0)

    %{
      text: text,
      color: decoded.color,
      style: Flags.style_for(decoded.scope),
      source_name: source_name()
    }
  end

  defp source_name, do: Application.get_env(:zone_server, :broadcast_source_name, "Server")

  defp via_name, do: {:via, Registry, {Aesir.ZoneServer.ProcessRegistry, __MODULE__}}
end
