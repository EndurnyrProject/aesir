defmodule Aesir.ZoneServer.Map.Coordinator do
  use GenServer
  use TypedStruct

  import Bitwise

  require Logger

  alias Aesir.Commons.InterServer.PubSub, as: ServerPubSub
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.Models.BossRespawn, as: BossRow
  alias Aesir.Commons.Utils.ServerTick
  alias Aesir.Net.ItemOnGround
  alias Aesir.Net.ItemVanished
  alias Aesir.Net.Snapshot, as: NetSnapshot
  alias Aesir.Net.SnapshotEntity
  alias Aesir.ZoneServer.Announcement
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.BossRespawn
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItem
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.ItemDrop.LootOwnership
  alias Aesir.ZoneServer.Mmo.MobManagement
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.PetManagement.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Ground.Trigger
  alias Aesir.ZoneServer.Npc.Events, as: NpcEvents
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Tomb
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Calculated
  alias Aesir.ZoneServer.Unit.Mob.Handlers.StatsHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Pet.Persistence, as: PetPersistence
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SnapshotBuilder
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.WorldId
  alias Phoenix.PubSub

  # Default per-map delta-snapshot flush cadence (~10 Hz); overridable at runtime
  # via the `:broadcast_interval_ms` app env (design Part 1, Part 3).
  @broadcast_interval 100
  # Stop redundancy (design Part 1): a unit drained as STANDING is re-broadcast for
  # this many flushes so a lost "it stopped" can't strand it one cell off.
  @stop_echoes 3

  @standing 0
  @moving 1

  # rAthena `flooritem_lifetime`: a ground item despawns 60 s after it lands.
  @ground_item_lifetime_ms 60_000
  # Cadence of the ground-item expiry sweep.
  @ground_item_sweep_ms 10_000

  # Tick cadence while the map has no connected observers: just often enough
  # to notice one arriving, instead of burning the 10 Hz snapshot loop on an
  # unobserved map. Connected corpses remain observers and keep the fast cadence.
  @idle_broadcast_interval 1000
  # How long a map must stay empty before its mobs are put to sleep, so players
  # hopping between adjacent maps don't churn sleep/wake sweeps.
  @mob_sleep_grace 30_000

  # Retry delay when a spawn attempt finds no walkable/unblocked cell (e.g. a
  # fixed spawn point temporarily vetoed by a dynamic blocker like an Ice
  # Wall). Short and fixed rather than the spawn's own respawn_time, so the
  # mob comes back as soon as the blocker clears instead of after a possibly
  # long respawn window.
  @spawn_retry_delay 5_000
  @spawn_position_attempts 100

  @typedoc """
  Per-map coordinator state. `map_data` is nil when the map is missing from the
  cache. `respawn_timers` holds each dead mob's pending respawn timer and spawn
  line, by instance id. `empty_since` is the monotonic millisecond the map last
  lost its living players, nil while any remain. `recently_stopped` counts the
  stop echoes left per unit.
  """
  typedstruct do
    field :map_name, String.t(), enforce: true
    field :map_data, MapData.t()
    field :spawn_data, [MobSpawn.t()], default: []

    field :respawn_timers, %{(integer() | reference()) => {reference(), MobSpawn.t()}},
      default: %{}

    field :pending_bosses, %{(integer() | reference()) => {BossRow.t(), integer() | nil}},
      default: %{}

    field :mob_supervisor_pid, pid()
    field :empty_since, integer()
    field :boss_deadlines, BossRespawn.deadlines(), default: %{}
    field :mobs_spawned, boolean(), default: false
    field :mobs_awake, boolean(), default: false
    field :hard_ai_due, integer()
    field :recently_stopped, %{{atom(), integer()} => non_neg_integer()}, default: %{}
  end

  @doc """
  Starts a map coordinator.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    map_name = Keyword.fetch!(opts, :map_name)
    {name, opts} = Keyword.pop(opts, :name, via_tuple(map_name))

    case name do
      nil -> GenServer.start_link(__MODULE__, opts)
      _ -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc """
  Places rolled drops on the ground around `{x, y}`.

  Each entry is a `GroundItem.drop_entry/0`, `{nameid, amount, item_x, item_y,
  identified}` with the item's other attributes (or just its random options) as
  an optional sixth element, as
  produced by `DropCalculator` (scatter already resolved). The coordinator is the single
  writer of the ground-item store, so placement routes through here. Pass an
  `ownership:` option to stamp pickup rights onto every item in the call.
  """
  @spec drop_items(
          String.t(),
          [GroundItem.drop_entry()],
          integer(),
          integer(),
          keyword()
        ) ::
          :ok
  def drop_items(map_name, items, x, y, opts \\ []) do
    GenServer.cast(server(map_name), {:drop_items, items, x, y, opts})
  end

  @doc """
  Atomically claims the ground item `ground_id` for `char_id`.

  Returns `{:ok, GroundItem.t()}` for the winner (and broadcasts the vanish to
  in-range players), `{:error, :protected}` when pickup rights deny the claim,
  or `{:error, :gone}` if it was already taken or expired.
  """
  @spec claim_item(String.t(), pos_integer(), integer(), LootOwnership.party_ctx()) ::
          {:ok, GroundItem.t()} | {:error, :gone} | {:error, :protected}
  def claim_item(
        map_name,
        ground_id,
        char_id,
        party_ctx \\ %{party_id: 0, pickup_share: false}
      ) do
    GenServer.call(server(map_name), {:claim_item, ground_id, char_id, party_ctx})
  end

  @doc "Claims a floor item for a looter monster, without player pickup protection."
  @spec claim_loot_item(String.t(), pos_integer()) ::
          {:ok, GroundItem.t()} | {:error, :gone}
  def claim_loot_item(map_name, ground_id) do
    GenServer.call(server(map_name), {:claim_loot_item, ground_id})
  end

  @impl true
  def init(opts) do
    map_name = Keyword.fetch!(opts, :map_name)

    # Load map geometry
    map_data =
      case MapCache.get(map_name) do
        {:ok, data} -> data
        {:error, _} -> nil
      end

    # Load spawn configurations
    spawn_data =
      case MobManagement.get_spawns_for_map(map_name) do
        {:ok, spawns} -> spawns
        {:error, _} -> []
      end

    # Start the mob supervisor for this map. Under a per-test coordinator a
    # per-test supervisor is already registered in ProcessTree; reuse it instead
    # of re-registering (which would collide with the globally-booted one).
    mob_supervisor_pid =
      case ProcessTree.get({MobSupervisor, map_name}) do
        nil ->
          {:ok, pid} = MobSupervisor.start_link(map_name)
          pid

        pid when is_pid(pid) ->
          pid
      end

    state = %__MODULE__{
      map_name: map_name,
      map_data: map_data,
      spawn_data: spawn_data,
      mob_supervisor_pid: mob_supervisor_pid,
      # Boot-reconciled boss deadlines, consulted (never acted on) by this
      # map's first spawn. See `spawn_initial_mob/2`.
      boss_deadlines: BossRespawn.deadlines_for(map_name)
    }

    # Mobs are spawned lazily on the first tick that sees a player on this map
    # (see :broadcast_tick), so boot doesn't create 60k+ mob processes at once.
    ServerPubSub.subscribe_to_announcements()
    schedule_item_sweep()
    schedule_broadcast(idle_broadcast_interval())

    {:ok, schedule_hard_ai(state)}
  end

  @doc """
  Notifies the coordinator that a mob has died.

  `killer_char_id` is the player the death event attaches to: the killing
  blow's reward owner, else the loot-priority player, else `nil`. When the
  dying mob carries an `owner_event` (rAthena OnMyMobDead) it fires attached to
  that player while online, and detached otherwise.
  """
  @spec mob_died(String.t(), integer(), integer() | nil) :: :ok
  def mob_died(map_name, instance_id, killer_char_id \\ nil) do
    clean_name = String.replace_suffix(map_name, ".gat", "")
    GenServer.cast(server(clean_name), {:mob_died, instance_id, killer_char_id})
  end

  @doc """
  Summons a single mob at `{x, y}` and registers it so it is attackable.

  Runs the same spawn machinery as the map's own spawns (collision-checked
  instance id, `MobState` build, supervised session, and `UnitRegistry`
  registration), so the mob can be targeted, damaged and killed. Summoned mobs
  carry a respawn time of 0 and are not re-spawned on death.

  A negative coordinate searches within one cell of `source_position: {x, y}`
  when supplied, using `source_map:` when it differs from the summon map.
  Coordinates on or outside the map border pick a random walkable cell.
  `aggressive: true` starts
  the mob under the Dead Branch mode change
  (`StatsHandler.apply_dead_branch_mode/1`). `name:` is the display name a
  script gave it (see `MobState.set_name/2`); without it the mob shows its
  database Name.

  Returns `{:ok, instance_id}`, or `{:error, :map_not_found}` when no
  coordinator runs for `map_name`, or `{:error, reason}` from the spawn.
  """
  @spec summon_mob(String.t(), integer(), integer(), integer(), keyword()) ::
          {:ok, integer()} | {:error, term()}
  def summon_mob(map_name, mob_id, x, y, opts \\ []) do
    clean_name = String.replace_suffix(map_name, ".gat", "")

    case lookup_server(clean_name) do
      [{_pid, _}] ->
        GenServer.call(server(clean_name), {:summon_mob, mob_id, x, y, opts})

      [] ->
        {:error, :map_not_found}
    end
  end

  @doc """
  Summons a follower at its selected cell, skipping only the cell reroll.
  The selected cell must still be within the map.
  """
  @spec summon_follower(String.t(), integer(), integer(), integer(), integer()) ::
          {:ok, integer()} | {:error, term()}
  def summon_follower(map_name, mob_id, x, y, master_id) do
    clean_name = String.replace_suffix(map_name, ".gat", "")

    case lookup_server(clean_name) do
      [{_pid, _}] ->
        GenServer.call(server(clean_name), {:summon_follower, mob_id, x, y, master_id})

      [] ->
        {:error, :map_not_found}
    end
  end

  @doc """
  Spawns a single monster at a random walkable cell inside a rectangle, the
  `areamonster` script-command path. Like `summon_mob/5` the mob is attackable,
  carries a respawn time of 0 and is not re-spawned on death; unlike it, the
  spawn cell is picked uniformly from the (normalized) `{x1, y1, x2, y2}` box
  each call, so a `:amount` loop lands each instance on its own cell.
  """
  @spec summon_mob_area(
          String.t(),
          integer(),
          {integer(), integer(), integer(), integer()},
          keyword()
        ) ::
          {:ok, integer()} | {:error, term()}
  def summon_mob_area(map_name, mob_id, area, opts \\ []) do
    clean_name = String.replace_suffix(map_name, ".gat", "")

    case lookup_server(clean_name) do
      [{_pid, _}] ->
        GenServer.call(server(clean_name), {:summon_mob_area, mob_id, area, opts})

      [] ->
        {:error, :map_not_found}
    end
  end

  @impl true
  def handle_cast({:drop_items, items, _x, _y, opts}, state) do
    stamp = ownership_stamp(opts)

    Enum.each(items, fn entry ->
      {nameid, amount, item_x, item_y, identified, extras} = with_extras(entry)
      item_opts = Keyword.merge(stamp, Map.to_list(extras))
      item = GroundItem.new(nameid, amount, item_x, item_y, identified, item_opts)
      GroundItemStore.put(state.map_name, item)

      Broadcast.to_in_range(
        state.map_name,
        item_x,
        item_y,
        Config.view_range(),
        %ItemOnGround{
          ground_id: item.id,
          nameid: item.nameid,
          amount: item.amount,
          x: item.x,
          y: item.y,
          sub_x: item.sub_x,
          sub_y: item.sub_y,
          identified: item.identified,
          is_falling: true
        }
      )
    end)

    {:noreply, state}
  end

  @impl true
  def handle_cast({:mob_died, instance_id, killer_char_id}, state) do
    # Get mob data from UnitRegistry to find spawn config
    case UnitRegistry.get_unit(:mob, instance_id) do
      {:error, :not_found} ->
        {:noreply, state}

      {:ok, {_module, mob, _pid}} ->
        Trigger.on_removed({:mob, instance_id})
        UnitRegistry.unregister_unit(:mob, instance_id)
        SpatialIndex.remove_unit(:mob, instance_id)

        dispatch_owner_event(mob.owner_event, killer_char_id)

        {:noreply, schedule_mob_respawn(state, instance_id, mob)}
    end
  end

  # Summoned mobs have no map spawn line; death is terminal for them.
  defp schedule_mob_respawn(state, _instance_id, %{spawn_ref: %{summoned: true}}),
    do: state

  defp schedule_mob_respawn(state, instance_id, mob) do
    spawn_config = mob.spawn_ref
    delay = respawn_delay(spawn_config, mob.mob_data)

    state =
      if spawn_config.boss do
        track_boss(state, instance_id, BossRespawn.record(mob, delay))
      else
        state
      end

    arm_respawn(state, instance_id, spawn_config, delay)
  end

  defp arm_respawn(state, key, spawn_config, delay) do
    timer = Process.send_after(self(), {:respawn_mob, key}, delay)
    put_in(state.respawn_timers[key], {timer, spawn_config})
  end

  # A new observer can see the tomb immediately. Only the area broadcast waits.
  defp track_boss(state, key, row) do
    tomb =
      if row.killed_at && BossRespawn.tomb_enabled?(row.map_name) do
        elapsed = DateTime.diff(DateTime.utc_now(), row.killed_at, :millisecond)

        case Config.mvp_tomb_delay() - elapsed do
          remaining when remaining > 0 ->
            gid = Tomb.place(row)
            Process.send_after(self(), {:show_tomb, key, gid}, remaining)
            gid

          _due ->
            Tomb.show(row)
        end
      end

    put_in(state.pending_bosses[key], {row, tomb})
  end

  defp finish_respawn(state, nil), do: state

  defp finish_respawn(state, key) do
    {pending, bosses} = Map.pop(state.pending_bosses, key)

    if pending do
      {row, tomb} = pending
      if tomb, do: Tomb.hide(tomb)
      BossRespawn.finish(row)
    end

    %{state | pending_bosses: bosses, respawn_timers: Map.delete(state.respawn_timers, key)}
  end

  defp with_extras({nameid, amount, x, y, identified}),
    do: {nameid, amount, x, y, identified, %{}}

  defp with_extras({_nameid, _amount, _x, _y, _identified, extras} = entry) when is_map(extras),
    do: entry

  defp with_extras({nameid, amount, x, y, identified, options}),
    do: {nameid, amount, x, y, identified, %{random_options: options}}

  defp ownership_stamp(opts) do
    case Keyword.fetch(opts, :ownership) do
      :error ->
        []

      {:ok, {%LootOwnership{first: nil, second: nil, third: nil}, boss?}}
      when is_boolean(boss?) ->
        []

      {:ok, {%LootOwnership{} = ownership, boss?}} when is_boolean(boss?) ->
        owners = {ownership.first, ownership.second, ownership.third}
        unlock_at = LootOwnership.deadlines(boss?, System.monotonic_time(:millisecond))
        [owners: owners, unlock_at: unlock_at]

      {:ok, {{nil, nil, nil}, unlock_at}} when tuple_size(unlock_at) == 3 ->
        []

      {:ok, {owners, unlock_at}} when tuple_size(owners) == 3 and tuple_size(unlock_at) == 3 ->
        [owners: owners, unlock_at: unlock_at]
    end
  end

  @impl true
  def handle_call(
        {:move_npc, {_, _, map} = target, x, y, heading},
        _from,
        %{map_name: map} = state
      ) do
    {:reply, Relocation.commit(target, x, y, heading), state}
  end

  def handle_call({:claim_item, ground_id, char_id, party_ctx}, _from, state) do
    with {:ok, item} <- GroundItemStore.get(state.map_name, ground_id),
         :ok <-
           LootOwnership.can_claim?(
             item,
             char_id,
             party_ctx,
             System.monotonic_time(:millisecond)
           ),
         {:ok, %GroundItem{} = claimed} <- GroundItemStore.claim(state.map_name, ground_id) do
      Broadcast.to_in_range(
        state.map_name,
        claimed.x,
        claimed.y,
        Config.view_range(),
        %ItemVanished{ground_id: ground_id, reason: :PICKED_UP}
      )

      {:reply, {:ok, claimed}, state}
    else
      {:error, reason} when reason in [:gone, :protected] ->
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call({:claim_loot_item, ground_id}, _from, state) do
    result = GroundItemStore.claim(state.map_name, ground_id)

    with {:ok, item} <- result do
      Broadcast.to_in_range(
        state.map_name,
        item.x,
        item.y,
        Config.view_range(),
        %ItemVanished{ground_id: ground_id, reason: :PICKED_UP}
      )
    end

    {:reply, result, state}
  end

  @impl true
  def handle_call({:summon_mob, mob_id, x, y, opts}, _from, state) do
    summon_mob_at(mob_id, summon_position({x, y}, state.map_data, opts), opts, state)
  end

  def handle_call({:summon_follower, mob_id, x, y, master_id}, _from, state) do
    summon_mob_at(mob_id, {:ok, {x, y}}, [master_id: master_id], state)
  end

  def handle_call({:summon_mob_area, mob_id, area, opts}, _from, state) do
    case MobManagement.get_mob_by_id(mob_id) do
      {:ok, mob_data} ->
        case random_rect_cell(area, state.map_data, @spawn_position_attempts) do
          {:ok, position} ->
            {result, new_state} = place_mob(mob_data, position, opts, state)
            {:reply, result, new_state}

          {:error, :no_walkable_cell} = error ->
            {:reply, error, state}
        end

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_info({:announcement, packet}, state) do
    Announcement.deliver_local(packet, state.map_name)
    {:noreply, state}
  end

  @impl true
  def handle_info({:server_announce, event}, state) do
    PubSub.broadcast(Aesir.PubSub, "map:#{state.map_name}", {:map_announcement, event.message})
    {:noreply, state}
  end

  @impl true
  def handle_info({:show_tomb, key, gid}, state) do
    if match?({_row, ^gid}, state.pending_bosses[key]), do: Tomb.reveal(gid)
    {:noreply, state}
  end

  def handle_info({:respawn_mob, %MobSpawn{} = spawn_config}, state) do
    key =
      if spawn_config.boss do
        Enum.find_value(state.respawn_timers, fn
          {id, {_timer, ^spawn_config}} -> id
          _other -> nil
        end)
      end

    {:noreply, spawn_single_mob(spawn_config, state, key)}
  end

  def handle_info({:respawn_mob, key}, state) do
    case state.respawn_timers[key] do
      {_timer, spawn_config} -> {:noreply, spawn_single_mob(spawn_config, state, key)}
      nil -> {:noreply, state}
    end
  end

  @impl true
  def handle_info(:broadcast_tick, state) do
    observers = SpatialIndex.get_players_on_map(state.map_name)
    has_observers = observers != []
    has_living_players = Enum.any?(observers, &living_player?/1)
    state = manage_mob_activity(has_living_players, state)

    state =
      if has_observers do
        deliver_snapshots(state)
      else
        # Nobody is observing: keep the dirty set from accumulating while mobs
        # finish their walks, but skip snapshot building entirely.
        Movement.drain_dirty(state.map_name)
        %{state | recently_stopped: %{}}
      end

    schedule_broadcast(
      if has_observers, do: broadcast_interval(), else: idle_broadcast_interval()
    )

    {:noreply, state}
  end

  # The monster hard AI pass, every 100 ms per player on the map
  # (`MobSupervisor.drive_hard_ai/2`); the mobs' own 1 s tick runs the lazy AI.
  @impl true
  def handle_info(:hard_ai_tick, %{mobs_awake: true} = state) do
    Metrics.mob_ai("mob_dispatch", state.hard_ai_due, fn ->
      MobSupervisor.drive_hard_ai(state.map_name, SpatialIndex.get_players_on_map(state.map_name))
    end)

    {:noreply, schedule_hard_ai(state)}
  end

  def handle_info(:hard_ai_tick, state) do
    {:noreply, schedule_hard_ai(state, idle_broadcast_interval())}
  end

  @impl true
  def handle_info(:expire_ground_items, state) do
    state.map_name
    |> GroundItemStore.expire_due(System.monotonic_time(:millisecond), @ground_item_lifetime_ms)
    |> Enum.each(fn %GroundItem{} = item ->
      delete_expired_pet(item)

      Broadcast.to_in_range(
        state.map_name,
        item.x,
        item.y,
        Config.view_range(),
        %ItemVanished{ground_id: item.id, reason: :EXPIRED}
      )
    end)

    schedule_item_sweep()

    {:noreply, state}
  end

  defp delete_expired_pet(%GroundItem{cards: [_, low, high | _], nameid: nameid}) do
    pet_id = low ||| high <<< 16

    if pet_id != 0 and match?({:ok, _}, Catalog.by_egg(nameid)) do
      PetPersistence.delete(pet_id, nil)
    end
  end

  defp delete_expired_pet(%GroundItem{}), do: :ok

  defp deliver_snapshots(state) do
    started = if Metrics.enabled?(), do: System.monotonic_time()

    {deliveries, recently_stopped} =
      flush_snapshots(state.map_name, state.recently_stopped, ServerTick.now())

    chunks_sent =
      Enum.reduce(deliveries, 0, fn {pid, chunks}, total ->
        Enum.each(chunks, &PlayerSession.send_packet(pid, &1))
        total + length(chunks)
      end)

    if started do
      Metrics.elapsed(:"aesir.snapshot.flush.duration", started)
      Metrics.record(:"aesir.snapshot.flush.chunks", chunks_sent)
    end

    %{state | recently_stopped: recently_stopped}
  end

  @doc """
  Computes the per-observer delta-snapshot deliveries for one flush.

  Drains the map's dirty set, folds it into `recently_stopped` (stop redundancy),
  builds a `%Aesir.Net.SnapshotEntity{}` per dirty/echoed unit, and for each
  observing player on the map returns the dirty entities within that player's
  `view_range` (the square `SpatialIndex` measures) excluding the player's
  own entity, packed into datagram-sized `%Aesir.Net.Snapshot{}` chunks sharing
  the given `server_tick`.

  Returns `{deliveries, new_recently_stopped}` where `deliveries` is
  `[{player_pid, [chunk]}]`. Performs no sends, so the caller decides delivery;
  this keeps the timer-driven flush testable in isolation.
  """
  @spec flush_snapshots(
          String.t(),
          %{{atom(), integer()} => non_neg_integer()},
          non_neg_integer()
        ) ::
          {[{pid(), [NetSnapshot.t()]}], %{{atom(), integer()} => non_neg_integer()}}
  def flush_snapshots(map_name, recently_stopped, server_tick) do
    drained = Movement.drain_dirty(map_name)
    recently_stopped = update_recently_stopped(recently_stopped, drained)

    broadcast_keys =
      drained
      |> Enum.map(fn {unit_type, unit_id, _move_state} -> {unit_type, unit_id} end)
      |> Enum.concat(Map.keys(recently_stopped))
      |> Enum.uniq()

    keyed_entities =
      Enum.flat_map(broadcast_keys, fn key ->
        case SnapshotBuilder.entities_for([key]) do
          [entity] -> [{key, entity}]
          [] -> []
        end
      end)

    deliveries =
      map_name
      |> SpatialIndex.get_players_on_map()
      |> Enum.flat_map(&observer_delivery(&1, keyed_entities, server_tick))

    {deliveries, recently_stopped}
  end

  @spec update_recently_stopped(
          %{{atom(), integer()} => non_neg_integer()},
          [{atom(), integer(), 0 | 1}]
        ) :: %{{atom(), integer()} => non_neg_integer()}
  defp update_recently_stopped(recently_stopped, drained) do
    decremented =
      recently_stopped
      |> Enum.flat_map(fn {key, remaining} ->
        if remaining - 1 > 0, do: [{key, remaining - 1}], else: []
      end)
      |> Map.new()

    Enum.reduce(drained, decremented, fn
      {unit_type, unit_id, @standing}, acc ->
        Map.put(acc, {unit_type, unit_id}, @stop_echoes)

      {unit_type, unit_id, @moving}, acc ->
        Map.delete(acc, {unit_type, unit_id})
    end)
  end

  @spec observer_delivery(
          integer(),
          [{{atom(), integer()}, SnapshotEntity.t()}],
          non_neg_integer()
        ) :: [{pid(), [NetSnapshot.t()]}]
  defp observer_delivery(char_id, keyed_entities, server_tick) do
    with {:ok, pid} <- UnitRegistry.get_player_pid(char_id),
         {:ok, {_module, %PlayerState{} = state, _pid}} <- UnitRegistry.get_unit(:player, char_id),
         visible when visible != [] <-
           visible_entities(
             keyed_entities,
             char_id,
             state.x,
             state.y,
             state.view_range,
             state.visible_homunculi,
             state.visible_pets
           ) do
      [{pid, SnapshotBuilder.chunks_for(visible, {state.x, state.y}, server_tick)}]
    else
      _ -> []
    end
  end

  @spec visible_entities(
          [{{atom(), integer()}, SnapshotEntity.t()}],
          integer(),
          integer(),
          integer(),
          integer(),
          MapSet.t(integer()),
          MapSet.t(integer())
        ) :: [SnapshotEntity.t()]
  defp visible_entities(
         keyed_entities,
         char_id,
         px,
         py,
         view_range,
         visible_homunculi,
         visible_pets
       ) do
    keyed_entities
    |> Enum.reject(fn
      {{:player, ^char_id}, _entity} -> true
      {{:homunculus, gid}, _entity} -> not MapSet.member?(visible_homunculi, gid)
      {{:pet, gid}, _entity} -> not MapSet.member?(visible_pets, gid)
      _other -> false
    end)
    |> Enum.filter(fn {_key, entity} ->
      Geometry.in_tile_range?(px, py, entity.x, entity.y, view_range)
    end)
    |> Enum.map(fn {_key, entity} -> entity end)
  end

  defp via_tuple(map_name) do
    {:via, Registry, {Aesir.ZoneServer.MapRegistry, map_name}}
  end

  defp server(map_name) do
    ProcessTree.get({__MODULE__, map_name}) || via_tuple(map_name)
  end

  @doc false
  @spec writer(String.t()) :: pid() | nil
  def writer(map) do
    case lookup_server(map) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  defp lookup_server(map_name) do
    case ProcessTree.get({__MODULE__, map_name}) do
      nil -> Registry.lookup(Aesir.ZoneServer.MapRegistry, map_name)
      pid -> [{pid, :per_test}]
    end
  end

  # Mob Spawning Functions

  # Drives the mob population from living-player presence: the first living
  # player to reach the map triggers its initial spawn, a repopulated map wakes
  # its dormant mobs, and a map without living players sleeps them after grace.
  defp manage_mob_activity(true, state) do
    cond do
      not state.mobs_spawned ->
        Logger.debug("First player on #{state.map_name}, spawning mobs")

        # Summons/respawns that landed dormant before the first visit wake too.
        MobSupervisor.wake_all_mobs(state.map_name)

        %{state | mobs_spawned: true, mobs_awake: true, empty_since: nil}
        |> spawn_all_mobs()

      not state.mobs_awake ->
        Logger.debug("Players back on #{state.map_name}, waking mobs")
        MobSupervisor.wake_all_mobs(state.map_name)
        %{state | mobs_awake: true, empty_since: nil}

      true ->
        %{state | empty_since: nil}
    end
  end

  defp manage_mob_activity(false, %{mobs_awake: true} = state) do
    now = System.monotonic_time(:millisecond)
    empty_since = state.empty_since || now

    if now - empty_since >= mob_sleep_grace() do
      Logger.debug("#{state.map_name} empty for #{mob_sleep_grace()}ms, sleeping mobs")
      MobSupervisor.sleep_all_mobs(state.map_name)
      %{state | mobs_awake: false, empty_since: empty_since}
    else
      %{state | empty_since: empty_since}
    end
  end

  defp manage_mob_activity(false, state), do: state

  defp living_player?(character_id) do
    case UnitRegistry.get_unit(:player, character_id) do
      {:ok, {_module, player_state, _pid}} -> Unit.living?(player_state)
      {:error, :not_found} -> false
    end
  end

  defp spawn_all_mobs(state) do
    Enum.reduce(state.spawn_data, state, fn spawn_config, acc_state ->
      spawn_mob_group(spawn_config, acc_state)
    end)
  end

  defp spawn_mob_group(spawn_config, state) do
    Enum.reduce(1..spawn_config.amount, state, fn _i, acc_state ->
      spawn_initial_mob(spawn_config, acc_state)
    end)
  end

  # The consumption side of boot reconciliation, and the only place a
  # reconciled deadline is read. A boss with no pending deadline, or one whose
  # deadline has already passed, spawns as part of the map's normal first
  # spawn; a deadline still in the future skips the spawn entirely -- leaving
  # the durable row intact -- and arms a timer for the remaining interval, so
  # every path yields exactly one boss.
  #
  # Deadlines are consumed one per spawned instance, so two pending rows for
  # the same mob id resolve to two skipped spawns rather than one.
  @spec spawn_initial_mob(MobSpawn.t(), t()) :: t()
  defp spawn_initial_mob(spawn_config, state) do
    case state.boss_deadlines[spawn_config.mob] do
      [row | rest] when spawn_config.boss ->
        state = put_in(state.boss_deadlines[spawn_config.mob], rest)
        remaining = DateTime.diff(row.respawn_at, DateTime.utc_now(), :millisecond)
        key = make_ref()

        if remaining > 0 do
          state |> arm_respawn(key, spawn_config, remaining) |> track_boss(key, row)
        else
          state = put_in(state.pending_bosses[key], {row, nil})
          spawn_single_mob(spawn_config, state, key)
        end

      _no_deadline ->
        spawn_single_mob(spawn_config, state, nil)
    end
  end

  defp spawn_single_mob(spawn_config, state, key) do
    case MobManagement.get_mob_by_id(spawn_config.mob) do
      {:ok, mob_data} ->
        do_spawn_single_mob(spawn_config, mob_data, state, key)

      {:error, :mob_not_found} ->
        Logger.warning(
          "Spawn for #{state.map_name} references unknown mob id #{inspect(spawn_config.mob)}; skipping"
        )

        state
    end
  end

  defp do_spawn_single_mob(spawn_config, mob_data, state, key) do
    case calculate_spawn_position(spawn_config.spawn_area, state.map_data) do
      {:ok, {x, y}} ->
        case place_mob(mob_data, {x, y}, [spawn_ref: spawn_config], state) do
          {{:ok, _id}, new_state} -> finish_respawn(new_state, key)
          {{:error, _reason}, new_state} -> retry_spawn(new_state, spawn_config, key)
        end

      {:error, :no_walkable_cell} ->
        Logger.debug(
          "No walkable cell for mob #{inspect(spawn_config.mob)} spawn on #{state.map_name}; " <>
            "retrying in #{spawn_retry_delay()}ms"
        )

        retry_spawn(state, spawn_config, key)
    end
  end

  defp retry_spawn(state, %MobSpawn{boss: true} = config, nil),
    do: arm_respawn(state, make_ref(), config, spawn_retry_delay())

  defp retry_spawn(state, spawn_config, nil) do
    Process.send_after(self(), {:respawn_mob, spawn_config}, spawn_retry_delay())
    state
  end

  defp retry_spawn(state, spawn_config, key),
    do: arm_respawn(state, key, spawn_config, spawn_retry_delay())

  # After spawn, `:aggressive` (a random-group summon under `dead_branch_active`)
  # starts the held mode change after the slave mode, as in the reference.
  defp place_mob(mob_data, {x, y}, opts, state) do
    opts = Keyword.put(opts, :form_modes, mob_data.modes)
    opts = put_master_speed(opts, mob_data)
    instance_id = generate_mob_instance_id()
    spawn_ref = Keyword.get_lazy(opts, :spawn_ref, fn -> summon_spawn_ref(mob_data, x, y) end)

    mob_state =
      instance_id
      |> MobState.new(mob_data, spawn_ref, state.map_name, x, y)
      |> MobState.set_owner_event(Keyword.get(opts, :event))
      |> MobState.set_name(Keyword.get(opts, :name))
      |> MobState.set_master(Keyword.get(opts, :master_id))
      |> MobState.configure_summon(opts)

    # Respawns and summons on a currently-empty map start dormant; the
    # coordinator wakes them when a player next shows up.
    session_opts = [awake: state.mobs_awake, lifetime_ms: Keyword.get(opts, :lifetime_ms)]

    case MobSupervisor.spawn_mob(state.map_name, mob_state, session_opts) do
      {:ok, mob_pid} ->
        UnitRegistry.register_unit(:mob, instance_id, MobState, mob_state, mob_pid)
        :ok = StatsHandler.initialize_slave_mode(mob_state)

        if Keyword.get(opts, :aggressive, false),
          do: :ok = StatsHandler.apply_dead_branch_mode(mob_state)

        Trigger.on_appear({:mob, instance_id}, state.map_name, x, y)
        {{:ok, instance_id}, state}

      {:error, reason} ->
        UnitRegistry.release_unit_id(instance_id, :mob)
        Logger.error("Failed to start mob session #{inspect(mob_data.id)}: #{inspect(reason)}")
        {{:error, reason}, state}
    end
  end

  # A slave's base speed inherits its master's base speed; its mode selection is
  # the held SC_MODECHANGE the owner starts post-spawn, never a form rewrite.
  defp put_master_speed(opts, mob_data) do
    case Keyword.get(opts, :master_id) do
      master_id when is_integer(master_id) and master_id > 0 ->
        Keyword.put(opts, :master_speed, master_base_speed(master_id, mob_data))

      _none ->
        opts
    end
  end

  @doc """
  Returns the base speed a slave inherits from `master_id`, falling back to
  `mob_data`'s database speed while the master is not registered.
  """
  @spec master_base_speed(integer(), MobDefinition.t()) :: non_neg_integer()
  def master_base_speed(master_id, mob_data) do
    case UnitRegistry.get_unit(:mob, master_id) do
      {:ok, {_, %MobState{base: %Calculated{speed: speed}}, _}} -> speed
      _missing -> mob_data.walk_speed
    end
  end

  # Dispatches a dying mob's OnMyMobDead owner event.
  # The mob death path already chose the player it attaches to; with no such
  # player, or one no longer online, it runs detached. The DSL validated the
  # ref's "Name::OnLabel" shape at spawn time, so a split failure
  # here only means the field was set some other way and is logged, not raised.
  @spec dispatch_owner_event(String.t() | nil, integer() | nil) :: :ok
  defp dispatch_owner_event(nil, _killer_char_id), do: :ok
  defp dispatch_owner_event(owner_event, nil), do: NpcEvents.trigger(owner_event)

  defp dispatch_owner_event(owner_event, killer_char_id) do
    case UnitRegistry.get_player_pid(killer_char_id) do
      {:ok, pid} -> run_attached_owner_event(owner_event, pid)
      {:error, :not_found} -> NpcEvents.trigger(owner_event)
    end
  end

  defp run_attached_owner_event(owner_event, pid) do
    with [name, label] <- String.split(owner_event, "::", parts: 2),
         [{module, placement} | _rest] <- NpcRegistry.by_name(name) do
      PlayerSession.run_attached_event(pid, module, NpcRegistry.entity_id(placement), label)
    else
      [] ->
        Logger.warning("npc owner event: unknown name in #{inspect(owner_event)}")
        :ok

      _malformed ->
        Logger.warning("npc owner event: malformed ref #{inspect(owner_event)}")
        :ok
    end
  end

  # Respawn delay: the base plus, for a `boss_monster` line only, a uniform
  # offset in `0..variance - 1`; a status-immune mob's delay is then divided by
  # 100 and multiplied by the boss percentage (unless it is 100). Every delay is
  # floored at 1000 ms.
  @spec respawn_delay(MobSpawn.t(), MobDefinition.t()) :: pos_integer()
  defp respawn_delay(%MobSpawn{} = spawn, %MobDefinition{modes: modes}) do
    base = spawn.respawn_time + random_variance(spawn)
    percentage = Config.boss_respawn_delay_percentage()

    scaled =
      if :status_immune in modes and percentage != 100,
        do: div(base, 100) * percentage,
        else: base

    max(scaled, 1000)
  end

  @spec random_variance(MobSpawn.t()) :: non_neg_integer()
  defp random_variance(%MobSpawn{boss: true, respawn_variance: variance}) when variance > 0,
    do: :rand.uniform(variance) - 1

  defp random_variance(%MobSpawn{}), do: 0

  # NOTE: summoned mobs (Dead Branch etc.) have no map spawn config; we fabricate
  # a minimal MobSpawn marked summoned so death is terminal instead of respawning.
  defp summon_spawn_ref(mob_data, x, y) do
    %MobSpawn{
      mob: mob_data.id,
      amount: 1,
      respawn_time: 0,
      summoned: true,
      spawn_area: %MobSpawn.SpawnArea{x: x, y: y, xs: 0, ys: 0}
    }
  end

  # Picks a spawn cell using rAthena spawn-line semantics: `x: 0, y: 0` means a
  # random walkable cell anywhere on the map (the common case in imported spawn
  # data), `xs`/`ys` > 0 a random walkable cell in the area around `{x, y}`, and
  # a bare `{x, y}` the exact cell.

  defp calculate_spawn_position(%MobSpawn.SpawnArea{x: 0, y: 0}, %MapData{} = map_data) do
    random_walkable_cell(map_data, @spawn_position_attempts)
  end

  defp calculate_spawn_position(%MobSpawn.SpawnArea{xs: 0, ys: 0} = spawn_area, map_data) do
    fixed_position(map_data, max(spawn_area.x, 0), max(spawn_area.y, 0))
  end

  defp calculate_spawn_position(spawn_area, map_data) do
    random_area_cell(spawn_area, map_data, @spawn_position_attempts)
  end

  defp summon_mob_at(mob_id, position_result, opts, state) do
    with {:ok, mob_data} <- MobManagement.get_mob_by_id(mob_id),
         {:ok, position} <- position_result,
         {:ok, position} <- validate_summon_bounds(position, state.map_data) do
      {result, new_state} = place_mob(mob_data, position, opts, state)
      {:reply, result, new_state}
    else
      {:error, _reason} = error -> {:reply, error, state}
    end
  end

  defp summon_position({x, y} = position, %MapData{} = map_data, opts)
       when x < 0 or y < 0 do
    case Keyword.fetch(opts, :source_position) do
      {:ok, source} ->
        source_map = Keyword.get(opts, :source_map, map_data.name)
        position = Cell.random_traversable_near(source_map, source, 1)
        summon_position(position, map_data, [])

      :error ->
        random_summon_position(position, map_data)
    end
  end

  defp summon_position(position, map_data, _opts), do: random_summon_position(position, map_data)

  defp random_summon_position({x, y} = original, %MapData{xs: xs, ys: ys} = map_data)
       when x <= 0 or y <= 0 or x >= xs or y >= ys do
    case Cell.random_traversable_inland(map_data.name) do
      {:ok, position} -> {:ok, position}
      :error -> validate_summon_bounds(original, map_data)
    end
  end

  defp random_summon_position({x, y}, _map_data), do: {:ok, {x, y}}

  defp validate_summon_bounds({x, y} = position, %MapData{xs: xs, ys: ys})
       when x >= 0 and x < xs and y >= 0 and y < ys,
       do: {:ok, position}

  defp validate_summon_bounds(_position, _map_data), do: {:error, :no_walkable_cell}

  defp fixed_position(%MapData{name: map_name}, x, y) do
    if Cell.dynamically_blocked?(map_name, x, y),
      do: {:error, :no_walkable_cell},
      else: {:ok, {x, y}}
  end

  defp fixed_position(_map_data, x, y), do: {:ok, {x, y}}

  defp random_walkable_cell(_map_data, 0), do: {:error, :no_walkable_cell}

  defp random_walkable_cell(%MapData{xs: width, ys: height} = map_data, attempts) do
    x = :rand.uniform(width) - 1
    y = :rand.uniform(height) - 1

    cond do
      Cell.traversable?(map_data.name, x, y) -> {:ok, {x, y}}
      attempts > 1 -> random_walkable_cell(map_data, attempts - 1)
      true -> {:error, :no_walkable_cell}
    end
  end

  defp random_area_cell(_spawn_area, _map_data, 0), do: {:error, :no_walkable_cell}

  defp random_area_cell(spawn_area, map_data, attempts) do
    x = spawn_area.x + :rand.uniform(spawn_area.xs * 2 + 1) - spawn_area.xs - 1
    y = spawn_area.y + :rand.uniform(spawn_area.ys * 2 + 1) - spawn_area.ys - 1

    cond do
      not match?(%MapData{}, map_data) -> {:error, :no_walkable_cell}
      Cell.traversable?(map_data.name, x, y) -> {:ok, {x, y}}
      attempts > 1 -> random_area_cell(spawn_area, map_data, attempts - 1)
      true -> {:error, :no_walkable_cell}
    end
  end

  # A random walkable cell inside a normalized rectangle (`areamonster`), the
  # coordinate counterpart of `random_area_cell/3` for center+radius spawns.
  defp random_rect_cell(_area, _map_data, 0), do: {:error, :no_walkable_cell}

  defp random_rect_cell({x1, y1, x2, y2}, map_data, attempts) do
    x = min(x1, x2) + :rand.uniform(abs(x2 - x1) + 1) - 1
    y = min(y1, y2) + :rand.uniform(abs(y2 - y1) + 1) - 1

    cond do
      not match?(%MapData{}, map_data) -> {:error, :no_walkable_cell}
      Cell.traversable?(map_data.name, x, y) -> {:ok, {x, y}}
      attempts > 1 -> random_rect_cell({x1, y1, x2, y2}, map_data, attempts - 1)
      true -> {:error, :no_walkable_cell}
    end
  end

  # Range: 2 to 1,999,999, matching rAthena's floor item ID range.
  defp generate_mob_instance_id do
    case WorldId.allocate(2..1_999_999, :mob) do
      {:ok, instance_id} -> instance_id
      {:error, :exhausted} -> raise "world ID range exhausted"
    end
  end

  defp schedule_item_sweep,
    do: Process.send_after(self(), :expire_ground_items, @ground_item_sweep_ms)

  defp schedule_broadcast(interval), do: Process.send_after(self(), :broadcast_tick, interval)

  @hard_ai_interval 100
  defp schedule_hard_ai(state, interval \\ @hard_ai_interval) do
    due = System.monotonic_time(:millisecond) + interval
    Process.send_after(self(), :hard_ai_tick, interval)
    %{state | hard_ai_due: due}
  end

  @doc "The per-map delta-snapshot flush interval in milliseconds."
  @spec broadcast_interval() :: pos_integer()
  def broadcast_interval,
    do: Application.get_env(:zone_server, :broadcast_interval_ms, @broadcast_interval)

  @doc "The tick interval in milliseconds while a map has no players."
  @spec idle_broadcast_interval() :: pos_integer()
  def idle_broadcast_interval,
    do: Application.get_env(:zone_server, :idle_broadcast_interval_ms, @idle_broadcast_interval)

  @doc "How long a map must stay empty before its mobs are put to sleep."
  @spec mob_sleep_grace() :: pos_integer()
  def mob_sleep_grace,
    do: Application.get_env(:zone_server, :mob_sleep_grace_ms, @mob_sleep_grace)

  @doc "Retry delay when a spawn attempt finds no walkable/unblocked cell."
  @spec spawn_retry_delay() :: pos_integer()
  def spawn_retry_delay,
    do: Application.get_env(:zone_server, :spawn_retry_delay_ms, @spawn_retry_delay)

  @impl true
  def terminate(reason, state) do
    Logger.info("Map coordinator for #{state.map_name} terminating: #{inspect(reason)}")

    # Terminate all mobs on this map, then the (linked) supervisor itself so
    # it doesn't outlive the coordinator and orphan its Registry entry.
    if state.mob_supervisor_pid do
      MobSupervisor.terminate_all_mobs(state.map_name)
      MobSupervisor.stop(state.map_name)
    end

    :ok
  end
end
