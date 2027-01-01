defmodule Aesir.ZoneServer.Script.Dsl.NpcControl do
  @moduledoc """
  NPC lifecycle and world-control buildins for the script DSL: mob summons
  and kills, map cell flags, mob/player counting, NPC events and timers,
  NPC chat/display/enable/hide/cloak state, and waiting rooms.

  Imported into scripts via the `Aesir.ZoneServer.Script.Dsl` facade.
  """

  alias Aesir.ZoneServer.Script.Dsl.Variables

  require Logger

  import Aesir.ZoneServer.Script.Dsl.Internal, only: [no_player!: 2]

  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Net.ChatLine
  alias Aesir.Net.WaitingRoomInfo
  alias Aesir.Net.WaitingRoomRemoved
  alias Aesir.ZoneServer.Announcement.Flags
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.ScriptCells
  alias Aesir.ZoneServer.Mmo.MobManagement
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Npc.Events, as: NpcEvents
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Vars
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Moves one named placement on its own map, retaining its facing if omitted."
  @spec movenpc(Ctx.t(), String.t(), integer(), integer(), integer() | nil) :: Ctx.t()
  def movenpc(ctx, name, x, y, heading \\ nil)
  def movenpc(%Ctx{status: {:error, _}} = ctx, _, _, _, _), do: ctx

  def movenpc(%Ctx{} = ctx, name, x, y, heading) do
    with {:ok, target} <- MoveTarget.resolve(name),
         :ok <- Relocation.move(target, x, y, heading) do
      ctx
    else
      :not_found ->
        Logger.error("script: movenpc: NPC with ID '#{name}' was not found!")
        ctx

      {:error, reason} ->
        Logger.warning("script: movenpc: #{inspect(name)}: #{reason}")
        ctx
    end
  end

  @doc """
  Spawns a monster on the player's current map, registered so it is attackable.

  `opts` accepts `:mob_id` or `:mob_name` (one is required; `:mob_name` is the
  AEGIS name, matching `MobManagement.get_mob_by_name/1`; a negative `:mob_id`
  `-1 - type` draws every instance from random group `type`, the `MOBG_*`
  index: `-1` the Dead Branch group), `:at` as a `{x, y}`
  tuple, `:random` for a random walkable cell, or `:near` for a walkable cell
  next to the attached player, rolled per instance (rAthena's negative
  coordinates; a random cell without an attached player). `:at` defaults to the
  player's current position. `:map` spawns on an explicit map instead of the
  player's (rAthena `monster "map",...`; with `:map`, `:at` defaults to
  `:random`; `"this"` means the player's map, and an unknown map fails the command), `:amount` (spawn
  count, default 1), `:name` (optional display name, rAthena `monster`'s name
  argument: `"--en--"`/`"--ja--"` pick the database Name/JapaneseName, see
  `MobState.set_name/2`; without it the mob shows its database Name), and `:event` (optional, a `"Name::OnLabel"`
  ref — rAthena OnMyMobDead — run with the killer attached if the mob is
  later killed by a player; a malformed ref logs a warning and is dropped,
  the mob still spawns without it). A random-group monster starts aggressive
  while `Config.dead_branch_active?/0` holds. An unknown mob fails the command; a failed
  spawn or no map to spawn on spawns nothing, and in every case the script goes
  on (a failed instance is skipped and the next one is tried). Returns the
  context unchanged.

  Detached-capable: on a detached ctx an explicit `:map` still spawns, but
  without one (or with `"this"`) there is no player map, so nothing spawns
  and the script goes on.
  """
  @spec summon_mob(Ctx.t(), keyword()) :: Ctx.t()
  def summon_mob(%Ctx{status: {:error, _}} = ctx, _opts), do: ctx

  def summon_mob(%Ctx{} = ctx, opts) do
    case resolve_mob(opts) do
      {:ok, mob_data} -> spawn_mob_at(ctx, mob_data.id, opts)
      {:error, reason} -> Ctx.fail(ctx, :monster, reason)
    end
  end

  @doc """
  Spawns a random monster from the catalog, like `summon_mob/2` with a rolled id.

  `opts` accepts `:at`, `:map`, `:amount`, `:name`, and `:event` (see
  `summon_mob/2`). Fails the command if the catalog is empty.
  Detached-capable, same reasoning as `summon_mob/2`.
  """
  @spec summon_random_mob(Ctx.t(), keyword()) :: Ctx.t()
  def summon_random_mob(%Ctx{status: {:error, _}} = ctx, _opts), do: ctx

  def summon_random_mob(%Ctx{} = ctx, opts) do
    case MobManagement.get_all_mobs() do
      [] -> Ctx.fail(ctx, :monster, :no_mobs)
      mobs -> spawn_mob_at(ctx, Enum.random(mobs).id, opts)
    end
  end

  @doc """
  Spawns monsters at random walkable cells inside a rectangle — the
  `areamonster` script-command path.

  `opts` accepts `:mob_id` or `:mob_name` (one is required; `:mob_name` is the
  AEGIS name, matching `MobManagement.get_mob_by_name/1`), `:area` as a
  `{x1, y1, x2, y2}` rectangle (required), `:map` to spawn on an explicit map
  (defaults to the player's map, as does `"this"`; on a detached ctx without
  an explicit map nothing spawns), `:amount` (spawn
  count, default 1), `:name` (optional display name, as in `summon_mob/2`), and `:event`
  (optional OnMyMobDead ref, validated like `summon_mob/2`). Each instance
  lands on its own random walkable cell inside the rectangle; an unknown mob
  fails the command; an unknown map or a failed spawn spawns nothing for that
  instance. The script goes on in every case.
  """
  @spec summon_mob_area(Ctx.t(), keyword()) :: Ctx.t()
  def summon_mob_area(%Ctx{status: {:error, _}} = ctx, _opts), do: ctx

  def summon_mob_area(%Ctx{} = ctx, opts) do
    case resolve_mob(opts) do
      {:ok, mob_data} -> spawn_mob_area(ctx, mob_data.id, opts)
      {:error, reason} -> Ctx.fail(ctx, :areamonster, reason)
    end
  end

  @doc """
  Kills every mob on `map` that was summoned with the event label `event`
  (rAthena `killmonster`); the special label `"All"` kills every
  script-summoned mob on the map (spawn-table mobs are spared). Killed mobs are
  removed without firing their death event or scheduling a respawn.

  A map-management effect that does not touch player state: the context is
  returned unchanged, and it runs even on a detached ctx. An unloaded map is a
  no-op, matching rAthena.
  """
  @spec killmonster(Ctx.t(), String.t(), String.t()) :: Ctx.t()
  def killmonster(%Ctx{status: {:error, _}} = ctx, _map, _event), do: ctx

  def killmonster(%Ctx{} = ctx, map, "All") do
    MobSupervisor.kill_by_event(map, :all)
    ctx
  end

  def killmonster(%Ctx{} = ctx, map, event) do
    MobSupervisor.kill_by_event(map, event)
    ctx
  end

  @doc """
  Kills every mob on `map`, spawn-table mobs included (rAthena
  `killmonsterall`). Unlike `killmonster/3`, no event filter applies and
  regular map spawns are not spared. Killed mobs are removed without firing
  their death event or scheduling a respawn.

  A map-management effect that does not touch player state: the context is
  returned unchanged, and it runs even on a detached ctx. An unloaded map is
  a no-op, matching rAthena.
  """
  @spec killmonsterall(Ctx.t(), String.t()) :: Ctx.t()
  def killmonsterall(%Ctx{status: {:error, _}} = ctx, _map), do: ctx

  def killmonsterall(%Ctx{} = ctx, map) do
    MobSupervisor.kill_all(map)
    ctx
  end

  @doc """
  Applies the rAthena `setcell` buildin over a rectangular region: `type` is one
  of `:walkable`, `:shootable`, or `:icewall` (other rAthena cell constants warn
  and no-op), and `flag` sets (`1`) or clears (`0`) the trait. A world-effect
  that does not touch player state: the context is returned unchanged and it
  runs even on a detached ctx.
  """
  @spec setcell(
          Ctx.t(),
          String.t(),
          integer(),
          integer(),
          integer(),
          integer(),
          atom() | integer(),
          integer()
        ) ::
          Ctx.t()
  def setcell(%Ctx{status: {:error, _}} = ctx, _map, _x1, _y1, _x2, _y2, _type, _flag), do: ctx

  def setcell(%Ctx{} = ctx, map, x1, y1, x2, y2, type, flag) do
    ScriptCells.set(map, {x1, y1}, {x2, y2}, type, flag)
    ctx
  end

  @doc """
  Number of living mobs on `map` that were summoned with the event label
  `event` (rAthena `mobcount`); the special label `"all"` counts every living
  mob on the map. The special map name `"this"` targets the attached player's
  current map, which ends the script on a detached ctx. Returns -1 for an
  unknown map. A known map without a running mob supervisor counts 0.
  """
  @spec mobcount(Ctx.t(), String.t(), String.t()) :: integer()
  def mobcount(%Ctx{game_state: nil} = ctx, "this", _event), do: no_player!(ctx, "mobcount/3")
  def mobcount(%Ctx{game_state: gs} = ctx, "this", event), do: mobcount(ctx, gs.map_name, event)

  def mobcount(%Ctx{}, map, event) do
    if MapCache.exists?(map) do
      MobSupervisor.count_by_event(map, mobcount_filter(event))
    else
      -1
    end
  end

  defp mobcount_filter("all"), do: :all
  defp mobcount_filter(event), do: event

  @doc """
  Number of connected players currently on `map_name` (rAthena `getmapusers`),
  or -1 when the map is unknown. Pure read over the unit registry; ignores the
  ctx.
  """
  @spec getmapusers(Ctx.t(), String.t()) :: integer()
  def getmapusers(%Ctx{}, map_name) do
    if MapCache.exists?(map_name) do
      SpatialIndex.count_players_on_map(map_name)
    else
      -1
    end
  end

  @doc """
  Number of connected players inside the rectangle `{x1, y1}`-`{x2, y2}`
  (inclusive, any corner order) of `map_name` (rAthena `getareausers`), or -1
  when the map is unknown. Pure read over the spatial index; ignores the ctx.
  """
  @spec getareausers(Ctx.t(), String.t(), integer(), integer(), integer(), integer()) ::
          integer()
  def getareausers(%Ctx{}, map_name, x1, y1, x2, y2) do
    if MapCache.exists?(map_name) do
      length(SpatialIndex.get_players_in_area(map_name, x1, y1, x2, y2))
    else
      -1
    end
  end

  @doc """
  Runs `"Name::OnLabel"` detached from the player, waiting for the handler's
  immediate effects before continuing. `Npc.Events.trigger_script/1` releases
  the caller on completion, suspension, crash or timeout. An unresolved name
  or undeclared label logs a warning. Returns `ctx` unchanged.
  """
  @spec donpcevent(Ctx.t(), String.t()) :: Ctx.t()
  def donpcevent(%Ctx{status: {:error, _}} = ctx, _ref), do: ctx

  def donpcevent(%Ctx{} = ctx, ref) do
    NpcEvents.trigger_script(ref)
    ctx
  end

  @doc """
  Queues `"Name::OnLabel"` as an attached event for the *current* player
  (rAthena `doevent`). Resolves `name` through `Npc.Registry.by_name/1`;
  rAthena `doevent` targets exactly one NPC, so the first placement registered
  under `name` is used, logging a warning if the name maps to several. A
  label the target does not declare logs a warning and no-ops.

  The event is handed to the player's session (`PlayerSession.queue_npc_event/3`),
  where `NpcEventQueue.dispatch/3` queues it behind the calling script, since
  that script holds the player, and starts it as its own `Script.Interaction`
  once the script ends. The reference likewise queues an event fired while
  the player is already attached to an NPC.

  Halts `{:error, :no_player}` on a detached ctx: there is no live player
  session for the new interaction to attach to. When `ctx.session_pid` is `nil`
  even with `game_state` present, the command fails and the script goes on
  (an item-script ctx's shape, which runs inline on the session with no pid
  to queue on).
  """
  @spec doevent(Ctx.t(), String.t()) :: Ctx.t()
  def doevent(%Ctx{status: {:error, _}} = ctx, _ref), do: ctx
  def doevent(%Ctx{game_state: nil} = ctx, _ref), do: Ctx.halt(ctx, :no_player)

  def doevent(%Ctx{session_pid: nil} = ctx, _ref) do
    Ctx.fail(ctx, :doevent, :no_session)
  end

  def doevent(%Ctx{} = ctx, ref) do
    case split_ref(ref) do
      {:ok, name, label} ->
        dispatch_doevent(ctx, name, label)

      :error ->
        Logger.warning("npc doevent: malformed ref #{inspect(ref)}")
        ctx
    end
  end

  @doc """
  Arms the calling NPC's own timer, starting its session if needed (rAthena
  `initnpctimer`). Targets `ctx.npc_gid`; valid on both an attached and a
  detached ctx, since it mutates NPC state, not player state. A ctx with no
  `npc_gid` (e.g. an item script) logs a warning and no-ops. While the NPC has
  an attached player, the timer runs in that player's slot (`Npc.Session`).
  """
  @spec initnpctimer(Ctx.t()) :: Ctx.t()
  def initnpctimer(%Ctx{status: {:error, _}} = ctx), do: ctx
  def initnpctimer(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "initnpctimer/1")

  def initnpctimer(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.init_timer(gid)
    ctx
  end

  @doc """
  `initnpctimer` with one argument, told apart at runtime as the reference
  does (`script_isstring`): a string arms the timer of every placement
  registered under that name, the per-placement timer model applying to every
  duplicate sharing it (an unresolved name logs a warning and no-ops); an
  integer is the attach flag for the calling NPC (`initnpctimer/3`).
  """
  @spec initnpctimer(Ctx.t(), String.t() | integer()) :: Ctx.t()
  def initnpctimer(%Ctx{status: {:error, _}} = ctx, _arg), do: ctx

  def initnpctimer(%Ctx{} = ctx, flag) when is_integer(flag) do
    timer_with_flag(ctx, nil, flag, "initnpctimer", &NpcSession.init_timer/2)
  end

  def initnpctimer(%Ctx{} = ctx, name) do
    each_named(ctx, name, "initnpctimer/2", &NpcSession.init_timer/1)
  end

  @doc """
  `initnpctimer "<name>",<flag>`. A nonzero flag first attaches the script's
  player to the NPC, so the reset timer runs in the player's own slot and its
  labels run attached to that player; with no player attached the command
  does nothing (the reference's `script_rid2sd` failure). A zero flag is the
  named form.
  """
  @spec initnpctimer(Ctx.t(), String.t(), integer()) :: Ctx.t()
  def initnpctimer(%Ctx{status: {:error, _}} = ctx, _name, _flag), do: ctx

  def initnpctimer(%Ctx{} = ctx, name, flag) do
    timer_with_flag(ctx, name, flag, "initnpctimer", &NpcSession.init_timer/2)
  end

  @doc """
  Cancels the calling NPC's own pending timer fire and freezes its elapsed
  time (rAthena `stopnpctimer`). Targets `ctx.npc_gid`; valid on both an
  attached and a detached ctx. A ctx with no `npc_gid` logs a warning and
  no-ops. While the NPC has an attached player, that player's slot is
  cancelled instead.
  """
  @spec stopnpctimer(Ctx.t()) :: Ctx.t()
  def stopnpctimer(%Ctx{status: {:error, _}} = ctx), do: ctx
  def stopnpctimer(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "stopnpctimer/1")

  def stopnpctimer(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.stop_timer(gid)
    ctx
  end

  @doc """
  `stopnpctimer` with one argument: a string cancels the pending timer fire of
  every placement registered under that name (an unresolved name logs a
  warning and no-ops); an integer is the detach flag for the calling NPC
  (`stopnpctimer/3`).
  """
  @spec stopnpctimer(Ctx.t(), String.t() | integer()) :: Ctx.t()
  def stopnpctimer(%Ctx{status: {:error, _}} = ctx, _arg), do: ctx

  def stopnpctimer(%Ctx{} = ctx, flag) when is_integer(flag), do: stop_with_flag(ctx, nil, flag)

  def stopnpctimer(%Ctx{} = ctx, name) do
    each_named(ctx, name, "stopnpctimer/2", &NpcSession.stop_timer/1)
  end

  @doc """
  `stopnpctimer "<name>",<flag>`. A nonzero flag first detaches the NPC's
  attached player, so the NPC's own timer is the one stopped. A zero flag is
  the named form.
  """
  @spec stopnpctimer(Ctx.t(), String.t(), integer()) :: Ctx.t()
  def stopnpctimer(%Ctx{status: {:error, _}} = ctx, _name, _flag), do: ctx
  def stopnpctimer(%Ctx{} = ctx, name, flag), do: stop_with_flag(ctx, name, flag)

  @doc """
  Resumes the calling NPC's stopped timer from its frozen elapsed time; a
  running timer is left alone (rAthena `startnpctimer`).
  Targets `ctx.npc_gid`; valid on both an attached and a detached ctx. A ctx
  with no `npc_gid` logs a warning and no-ops. While the NPC has an attached
  player, the timer resumes in that player's slot instead.
  """
  @spec startnpctimer(Ctx.t()) :: Ctx.t()
  def startnpctimer(%Ctx{status: {:error, _}} = ctx), do: ctx
  def startnpctimer(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "startnpctimer/1")

  def startnpctimer(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.start_timer(gid)
    ctx
  end

  @doc """
  `startnpctimer` with one argument: a string resumes the timer of every
  placement registered under that name (an unresolved name logs a warning and
  no-ops); an integer is the attach flag for the calling NPC
  (`startnpctimer/3`).
  """
  @spec startnpctimer(Ctx.t(), String.t() | integer()) :: Ctx.t()
  def startnpctimer(%Ctx{status: {:error, _}} = ctx, _arg), do: ctx

  def startnpctimer(%Ctx{} = ctx, flag) when is_integer(flag) do
    timer_with_flag(ctx, nil, flag, "startnpctimer", &NpcSession.start_timer/2)
  end

  def startnpctimer(%Ctx{} = ctx, name) do
    each_named(ctx, name, "startnpctimer/2", &NpcSession.start_timer/1)
  end

  @doc """
  `startnpctimer "<name>",<flag>`. A nonzero flag first attaches the script's
  player, as `initnpctimer/3` does, so the timer resumes in that player's
  slot. A zero flag is the named form.
  """
  @spec startnpctimer(Ctx.t(), String.t(), integer()) :: Ctx.t()
  def startnpctimer(%Ctx{status: {:error, _}} = ctx, _name, _flag), do: ctx

  def startnpctimer(%Ctx{} = ctx, name, flag) do
    timer_with_flag(ctx, name, flag, "startnpctimer", &NpcSession.start_timer/2)
  end

  @doc """
  Sets the calling NPC's timer to `tick` elapsed milliseconds (rAthena `setnpctimer`).
  A stopped timer stays stopped at `tick`; a running one restarts from it, so only
  the labels due after `tick` fire. Targets `ctx.npc_gid`; valid on both an attached
  and a detached ctx.
  A ctx with no `npc_gid` fails the command (the reference's "Invalid NPC").
  """
  @spec setnpctimer(Ctx.t(), integer()) :: Ctx.t()
  def setnpctimer(%Ctx{status: {:error, _}} = ctx, _tick), do: ctx
  def setnpctimer(%Ctx{npc_gid: nil} = ctx, _tick), do: Ctx.fail(ctx, :setnpctimer, :invalid_npc)

  def setnpctimer(%Ctx{npc_gid: gid} = ctx, tick) do
    NpcSession.set_timer(gid, tick)
    ctx
  end

  @doc """
  Sets the timer of every placement registered under `name` to `tick`
  (rAthena `setnpctimer <tick>,"Name"`). An unresolved name fails the command.
  """
  @spec setnpctimer(Ctx.t(), integer(), String.t()) :: Ctx.t()
  def setnpctimer(%Ctx{status: {:error, _}} = ctx, _tick, _name), do: ctx

  def setnpctimer(%Ctx{} = ctx, tick, name) do
    case NpcRegistry.by_name(name) do
      [] ->
        Ctx.fail(ctx, :setnpctimer, :invalid_npc)

      entries ->
        Enum.each(entries, fn {_module, placement} ->
          NpcSession.set_timer(NpcRegistry.entity_id(placement), tick)
        end)

        ctx
    end
  end

  @doc """
  Reads the calling NPC's own timer's elapsed milliseconds (rAthena
  `getnpctimer`). Targets `ctx.npc_gid`; a pure read that ignores
  `ctx.status` and does not raise on a detached ctx, since npc timer state
  is not player state. A ctx with no `npc_gid` logs a warning and returns `0`.
  """
  @spec getnpctimer(Ctx.t()) :: integer()
  def getnpctimer(%Ctx{npc_gid: nil} = ctx) do
    warn_no_npc_gid(ctx, "getnpctimer/1")
    0
  end

  def getnpctimer(%Ctx{npc_gid: gid}), do: NpcSession.get_timer(gid)

  @doc """
  Reads the timer of the first placement registered under `name` (rAthena
  `getnpctimer("Name")`), logging a warning if `name` maps to several
  (same per-placement timer model as `initnpctimer/2`). An unresolved name
  logs a warning and returns `0`.
  """
  @spec getnpctimer(Ctx.t(), String.t()) :: integer()
  def getnpctimer(%Ctx{}, name) do
    case NpcRegistry.by_name(name) do
      [] ->
        Logger.warning("npc getnpctimer/2: unknown name #{inspect(name)}")
        0

      [{_module, placement} | _rest] = entries ->
        warn_if_ambiguous(entries, name, "getnpctimer/2")
        NpcSession.get_timer(NpcRegistry.entity_id(placement))
    end
  end

  @doc """
  Broadcasts overhead chat from an NPC (rAthena `npctalk`).

  By default the speaker is `ctx.npc_gid` and the audience is every player
  within view range of that NPC's own placement — resolved through
  `Npc.Registry.module_for_unit/1`, never from a player's position — so this
  behaves identically whether `ctx` is attached or detached; it mutates no
  player state.

  `opts` mirrors rAthena's optional tail:

  - `:npc` — speak as the placement registered under this name instead of
    `ctx.npc_gid`. An empty string means "the attached NPC", matching
    rAthena's `strlen(...) > 0` check; an ambiguous name warns and uses the
    first placement.
  - `:target` — a `Announcement.Flags` scope atom (`:area`, `:map`, `:all`,
    `:self`) or the raw `bc_*` integer a transpiled script passes.
    `:area` (the default) delivers in view range of the speaker, `:map` to
    everyone on the speaker's map, `:all` to every player on every node via
    the inter-server announce fan-out, and `:self` only to the attached
    player (a detached ctx warns and no-ops, as rAthena fails there too).

  rAthena's `<color>` argument has no counterpart in the `ChatLine` wire
  message and is dropped.

  The line is a local `ChatLine`, the same message player speech uses: the
  speaker's gid and the placement's `name` travel in their own fields and
  `text` is the words only, so the client formats it like any other speaker.

  A ctx with no `npc_gid` (e.g. an item script), or a `npc_gid`/`:npc` name
  that does not resolve to a registered placement, logs a warning and
  no-ops. Always returns `ctx`.
  """
  @spec npctalk(Ctx.t(), String.t(),
          npc: String.t() | nil,
          target: :area | :map | :all | :self | integer()
        ) :: Ctx.t()
  def npctalk(ctx, text, opts \\ [])
  def npctalk(%Ctx{status: {:error, _}} = ctx, _text, _opts), do: ctx

  def npctalk(%Ctx{} = ctx, text, opts) do
    case resolve_talker(ctx, Keyword.get(opts, :npc)) do
      {:ok, gid, placement} ->
        packet = %ChatLine{
          channel: :CHAT_LOCAL,
          sender_gid: gid,
          sender_name: placement.name,
          text: text
        }

        deliver_npctalk(ctx, packet, placement, npctalk_target(opts))
        ctx

      {:error, reason} ->
        Logger.warning("npc npctalk/3: #{reason}, no-op")
        ctx
    end
  end

  defp resolve_talker(%Ctx{npc_gid: nil}, npc) when npc in [nil, ""],
    do: {:error, "ctx has no npc_gid"}

  defp resolve_talker(%Ctx{npc_gid: gid}, npc) when npc in [nil, ""] do
    case NpcRegistry.module_for_unit(gid) do
      {:ok, {_module, placement}} -> {:ok, gid, placement}
      :error -> {:error, "gid #{gid} not registered"}
    end
  end

  defp resolve_talker(%Ctx{}, npc) do
    case NpcRegistry.by_name(npc) do
      [] ->
        {:error, "unknown name #{inspect(npc)}"}

      [{_module, placement} | _rest] = entries ->
        warn_if_ambiguous(entries, npc, "npctalk/3")
        {:ok, NpcRegistry.entity_id(placement), placement}
    end
  end

  defp npctalk_target(opts) do
    case Keyword.get(opts, :target, :area) do
      atom when atom in [:area, :map, :all, :self] -> atom
      flag when is_integer(flag) -> Flags.scope(flag, :area)
      other -> unknown_npctalk_target(other)
    end
  end

  defp unknown_npctalk_target(other) do
    Logger.warning("npc npctalk/3: unknown target #{inspect(other)}, using :area")
    :area
  end

  # A floating NPC is on no map, so rAthena's AREA and ALL_SAMEMAP sends reach
  # nobody: the recipient scan returns immediately for a negative map index.
  defp deliver_npctalk(_ctx, _packet, %Placement{map: nil}, target) when target in [:area, :map],
    do: :ok

  defp deliver_npctalk(_ctx, packet, placement, :area) do
    Broadcast.to_in_range(
      placement.map,
      placement.x,
      placement.y,
      Config.view_range(),
      packet
    )
  end

  defp deliver_npctalk(_ctx, packet, placement, :map) do
    placement.map
    |> SpatialIndex.get_players_on_map()
    |> Broadcast.to_players(packet)
  end

  defp deliver_npctalk(_ctx, packet, _placement, :all), do: PubSub.broadcast_announcement(packet)

  defp deliver_npctalk(%Ctx{char_id: nil}, _packet, _placement, :self) do
    Logger.warning("npc npctalk/3: target :self with no attached player, no-op")
    :ok
  end

  defp deliver_npctalk(%Ctx{char_id: char_id}, packet, _placement, :self) do
    Broadcast.to_player(char_id, packet)
  end

  @doc """
  Changes the display of the named NPC (rAthena `setnpcdisplay`): its sprite,
  display name, and/or size, applied to every placement registered under that
  name.

  `opts` accepts `:npc` (the target NPC name, required), `:sprite` (a view
  class id), `:display_name` (the new displayed name), and `:size` (`0` normal,
  `1` small, `2` big). Only the keys present are changed; the rest keep their
  current value. Valid on an attached or detached ctx; an unresolved name logs
  a warning and no-ops.
  """
  @spec set_npc_display(Ctx.t(),
          npc: String.t(),
          sprite: non_neg_integer() | nil,
          display_name: String.t() | nil,
          size: non_neg_integer()
        ) :: Ctx.t()
  def set_npc_display(%Ctx{status: {:error, _}} = ctx, _opts), do: ctx

  def set_npc_display(%Ctx{} = ctx, opts) do
    name = Keyword.fetch!(opts, :npc)

    overrides =
      opts
      |> Keyword.take([:sprite, :display_name, :size])
      |> Map.new(fn
        {:display_name, value} -> {:name, value}
        {key, value} -> {key, value}
      end)

    each_named(ctx, name, "set_npc_display/2", &NpcSession.set_display(&1, overrides))
  end

  @doc """
  Enables the calling NPC, restoring its visibility and clickability (rAthena
  `enablenpc`). Targets `ctx.npc_gid`; valid on both an attached and a
  detached ctx, since it mutates NPC state, not player state. A ctx with no
  `npc_gid` logs a warning and no-ops.

  Also clears the `hidden` flag set by `hideonnpc`, as rAthena's
  `NPCVIEW_ENABLE` clears `OPTION_HIDE`; a cloak (`cloakonnpc`) stays (see
  `Npc.Session`'s moduledoc).
  """
  @spec enablenpc(Ctx.t()) :: Ctx.t()
  def enablenpc(%Ctx{status: {:error, _}} = ctx), do: ctx
  def enablenpc(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "enablenpc/1")

  def enablenpc(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.set_enabled(gid, true)
    ctx
  end

  @doc """
  Enables every placement registered under `name` (rAthena
  `enablenpc("Name")`) — applies to every duplicate sharing the name, not
  just the first. An unresolved name logs a warning and no-ops.
  """
  @spec enablenpc(Ctx.t(), String.t()) :: Ctx.t()
  def enablenpc(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def enablenpc(%Ctx{} = ctx, name) do
    each_view_named(ctx, name, "enablenpc/2", &NpcSession.set_enabled(&1, true))
  end

  @doc """
  Disables the calling NPC, making it invisible and unclickable (rAthena
  `disablenpc`). Targets `ctx.npc_gid`; valid on both an attached and a
  detached ctx. A ctx with no `npc_gid` logs a warning and no-ops.

  Also sets the `hidden` flag, as rAthena's `NPCVIEW_DISABLE` sets
  `OPTION_HIDE`; see `enablenpc/1`.
  """
  @spec disablenpc(Ctx.t()) :: Ctx.t()
  def disablenpc(%Ctx{status: {:error, _}} = ctx), do: ctx
  def disablenpc(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "disablenpc/1")

  def disablenpc(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.set_enabled(gid, false)
    ctx
  end

  @doc """
  Disables every placement registered under `name` (rAthena
  `disablenpc("Name")`). An unresolved name logs a warning and no-ops.
  """
  @spec disablenpc(Ctx.t(), String.t()) :: Ctx.t()
  def disablenpc(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def disablenpc(%Ctx{} = ctx, name) do
    each_view_named(ctx, name, "disablenpc/2", &NpcSession.set_enabled(&1, false))
  end

  @doc """
  Opens a waiting room above the calling NPC. `limit` counts the NPC itself, so
  a limit of 8 admits 7 players. The optional trailing arguments are the event
  label (`"Name::OnLabel"`), the trigger count (defaults to `limit`), an entry
  fee (checked at join and paid on warp), and the minimum/maximum base level.
  Valid on a detached ctx; a second room on the same NPC no-ops.
  """
  @spec waitingroom(
          Ctx.t(),
          String.t(),
          pos_integer(),
          String.t(),
          non_neg_integer() | nil,
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer() | nil
        ) :: Ctx.t()
  def waitingroom(
        %Ctx{} = ctx,
        title,
        limit,
        event_ref \\ "",
        trigger \\ nil,
        zeny \\ 0,
        min_lvl \\ 1,
        max_lvl \\ nil
      ) do
    case {ctx.status, ctx.npc_gid} do
      {{:error, _}, _} ->
        ctx

      {:ok, nil} ->
        warn_no_npc_gid(ctx, "waitingroom/3")

      {:ok, gid} ->
        trigger = trigger || limit
        max_lvl = max_lvl || Config.max_base_level()

        case WaitingRoom.create(gid, title, limit, trigger, event_ref, zeny, min_lvl, max_lvl) do
          :ok ->
            broadcast_room_info(gid)
            ctx

          {:error, :already_exists} ->
            Logger.warning("npc waitingroom/3: gid #{gid} already has a room, no-op")
            ctx
        end
    end
  end

  @doc "Deletes the calling NPC's waiting room."
  @spec delwaitingroom(Ctx.t()) :: Ctx.t()
  def delwaitingroom(%Ctx{} = ctx), do: delwaitingroom(ctx, nil)

  @doc "Deletes the named NPC's waiting room."
  @spec delwaitingroom(Ctx.t(), String.t() | nil) :: Ctx.t()
  def delwaitingroom(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def delwaitingroom(%Ctx{} = ctx, name) do
    case room_gid_for(ctx, name) do
      nil ->
        ctx

      gid ->
        members = WaitingRoom.members(gid)
        WaitingRoom.delete(gid)
        Enum.each(members, &kick_member(&1, gid))
        broadcast_room_removed(gid)
        ctx
    end
  end

  @doc "Re-enables the calling NPC's waiting-room event, firing immediately if already met."
  @spec enablewaitingroomevent(Ctx.t()) :: Ctx.t()
  def enablewaitingroomevent(%Ctx{} = ctx), do: enablewaitingroomevent(ctx, nil)

  @doc "Re-enables the named NPC's waiting-room event."
  @spec enablewaitingroomevent(Ctx.t(), String.t() | nil) :: Ctx.t()
  def enablewaitingroomevent(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def enablewaitingroomevent(%Ctx{} = ctx, name) do
    case room_gid_for(ctx, name) do
      nil ->
        ctx

      gid ->
        refire_if_due(gid)
        ctx
    end
  end

  @doc "Disables the calling NPC's waiting-room event."
  @spec disablewaitingroomevent(Ctx.t()) :: Ctx.t()
  def disablewaitingroomevent(%Ctx{} = ctx), do: disablewaitingroomevent(ctx, nil)

  @doc "Disables the named NPC's waiting-room event."
  @spec disablewaitingroomevent(Ctx.t(), String.t() | nil) :: Ctx.t()
  def disablewaitingroomevent(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def disablewaitingroomevent(%Ctx{} = ctx, name) do
    case room_gid_for(ctx, name) do
      nil ->
        ctx

      gid ->
        WaitingRoom.disable_event(gid)
        ctx
    end
  end

  @doc """
  Warps up to `n` members (default: the trigger count) out of the calling NPC's
  waiting room, longest-waiting first. `map` may be a map name, `:random`, or
  `:save_point`. Each warped account id is recorded in `$@warpwaitingpc` and the
  count in `$@warpwaitingpcnum`.
  """
  @spec warpwaitingpc(Ctx.t(), String.t() | :random | :save_point, integer(), integer()) ::
          Ctx.t()
  def warpwaitingpc(%Ctx{status: {:error, _}} = ctx, _map, _x, _y), do: ctx
  def warpwaitingpc(%Ctx{} = ctx, map, x, y), do: warpwaitingpc(ctx, map, x, y, nil)

  @spec warpwaitingpc(
          Ctx.t(),
          String.t() | :random | :save_point,
          integer(),
          integer(),
          non_neg_integer() | nil
        ) :: Ctx.t()
  def warpwaitingpc(%Ctx{status: {:error, _}} = ctx, _map, _x, _y, _n), do: ctx

  def warpwaitingpc(%Ctx{npc_gid: nil} = ctx, _map, _x, _y, _n),
    do: warn_no_npc_gid(ctx, "warpwaitingpc/4")

  def warpwaitingpc(%Ctx{npc_gid: gid} = ctx, map, x, y, n) do
    case WaitingRoom.get(gid) do
      {:ok, room} ->
        count = n || room.trigger

        account_ids =
          room.members
          |> Enum.take(count)
          |> Enum.map(fn member ->
            warp_member(member, map, x, y, room.zeny)
            member.account_id
          end)

        Vars.put_server_temp("warpwaitingpc", account_ids)
        Vars.put_server_temp("warpwaitingpcnum", length(account_ids))
        ctx

      :error ->
        ctx
    end
  end

  @doc "Kicks the named character from the named NPC's waiting room."
  @spec waitingroomkick(Ctx.t(), String.t(), String.t()) :: Ctx.t()
  def waitingroomkick(%Ctx{status: {:error, _}} = ctx, _npc_name, _char_name), do: ctx

  def waitingroomkick(%Ctx{} = ctx, npc_name, char_name) do
    case room_gid_for(ctx, npc_name) do
      nil ->
        ctx

      gid ->
        case Enum.find(WaitingRoom.members(gid), &(&1.name == char_name)) do
          nil -> :ok
          member -> kick_member(member, gid)
        end

        WaitingRoom.kick(gid, char_name)
        ctx
    end
  end

  @doc "Kicks everyone out of the calling NPC's waiting room."
  @spec kickwaitingroomall(Ctx.t()) :: Ctx.t()
  def kickwaitingroomall(%Ctx{} = ctx), do: kickwaitingroomall(ctx, nil)

  @doc "Kicks everyone out of the named NPC's waiting room."
  @spec kickwaitingroomall(Ctx.t(), String.t() | nil) :: Ctx.t()
  def kickwaitingroomall(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def kickwaitingroomall(%Ctx{} = ctx, name) do
    case room_gid_for(ctx, name) do
      nil ->
        ctx

      gid ->
        members = WaitingRoom.members(gid)
        WaitingRoom.kick_all(gid)
        Enum.each(members, &kick_member(&1, gid))
        broadcast_room_info(gid)
        ctx
    end
  end

  @doc """
  Stores the calling NPC's waiting-room members' account ids in
  `.@waitingroom_users` and their count in `.@waitingroom_usercount`.
  """
  @spec getwaitingroomusers(Ctx.t()) :: Ctx.t()
  def getwaitingroomusers(%Ctx{} = ctx), do: getwaitingroomusers(ctx, nil)

  @spec getwaitingroomusers(Ctx.t(), String.t() | nil) :: Ctx.t()
  def getwaitingroomusers(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def getwaitingroomusers(%Ctx{} = ctx, name) do
    case room_gid_for(ctx, name) do
      nil ->
        ctx

      gid ->
        account_ids = Enum.map(WaitingRoom.members(gid), & &1.account_id)

        ctx
        |> Variables.set_local(:waitingroom_users, account_ids)
        |> Variables.set_local(:waitingroom_usercount, length(account_ids))
    end
  end

  @doc """
  Reads the calling NPC's waiting-room state for the given info `type` (0 users,
  1 limit, 2 trigger, 3 disabled, 4 title, 5 password, 16 event label, 32 full,
  33 over-trigger), or `-1` when the NPC has no room.
  """
  @spec getwaitingroomstate(Ctx.t(), integer()) :: term()
  def getwaitingroomstate(%Ctx{npc_gid: nil}, _type), do: -1

  def getwaitingroomstate(%Ctx{npc_gid: gid}, type), do: WaitingRoom.state(gid, type)

  @doc "Reads the named NPC's waiting-room state."
  @spec getwaitingroomstate(Ctx.t(), integer(), String.t()) :: term()
  def getwaitingroomstate(%Ctx{} = ctx, type, npc_name) do
    case room_gid_for(ctx, npc_name) do
      nil -> -1
      gid -> WaitingRoom.state(gid, type)
    end
  end

  @doc """
  Hides the calling NPC, making it invisible and unclickable regardless of
  its `enabled` flag (rAthena `hideonnpc`, `OPTION_HIDE`). Its OnTouch area
  still fires, as in the reference. Targets `ctx.npc_gid`; valid on
  both an attached and a detached ctx. A ctx with no `npc_gid` logs a
  warning and no-ops.
  """
  @spec hideonnpc(Ctx.t()) :: Ctx.t()
  def hideonnpc(%Ctx{status: {:error, _}} = ctx), do: ctx
  def hideonnpc(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "hideonnpc/1")

  def hideonnpc(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.set_hidden(gid, true)
    ctx
  end

  @doc """
  Hides every placement registered under `name` (rAthena
  `hideonnpc("Name")`). An unresolved name logs a warning and no-ops.
  """
  @spec hideonnpc(Ctx.t(), String.t()) :: Ctx.t()
  def hideonnpc(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def hideonnpc(%Ctx{} = ctx, name) do
    each_view_named(ctx, name, "hideonnpc/2", &NpcSession.set_hidden(&1, true))
  end

  @doc """
  Un-hides the calling NPC (rAthena `hideoffnpc`). Targets `ctx.npc_gid`;
  valid on both an attached and a detached ctx. A ctx with no `npc_gid` logs
  a warning and no-ops.

  Restores visibility only if the NPC is also enabled — a disabled, hidden
  NPC stays invisible after `hideoffnpc` until `enablenpc` runs too.
  """
  @spec hideoffnpc(Ctx.t()) :: Ctx.t()
  def hideoffnpc(%Ctx{status: {:error, _}} = ctx), do: ctx
  def hideoffnpc(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "hideoffnpc/1")

  def hideoffnpc(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.set_hidden(gid, false)
    ctx
  end

  @doc """
  Un-hides every placement registered under `name` (rAthena
  `hideoffnpc("Name")`). An unresolved name logs a warning and no-ops.
  """
  @spec hideoffnpc(Ctx.t(), String.t()) :: Ctx.t()
  def hideoffnpc(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def hideoffnpc(%Ctx{} = ctx, name) do
    each_view_named(ctx, name, "hideoffnpc/2", &NpcSession.set_hidden(&1, false))
  end

  @doc """
  Cloaks the calling NPC (rAthena `cloakonnpc`/`cloakonnpcself` without a
  name, `OPTION_CLOAK`): it is not shown and its OnTouch area does not fire,
  but it stays clickable and still counts as a nearby NPC. Targets
  `ctx.npc_gid`; valid on both an attached and a detached ctx. A ctx with no
  `npc_gid` logs a warning and no-ops. See `Npc.Session`'s moduledoc.
  """
  @spec cloakonnpc(Ctx.t()) :: Ctx.t()
  def cloakonnpc(%Ctx{status: {:error, _}} = ctx), do: ctx
  def cloakonnpc(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "cloakonnpc/1")

  def cloakonnpc(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.set_cloaked(gid, true)
    ctx
  end

  @doc """
  Cloaks every placement registered under `name` (rAthena `cloakonnpc("Name")`).
  An unresolved name logs a warning and no-ops.
  """
  @spec cloakonnpc(Ctx.t(), String.t()) :: Ctx.t()
  def cloakonnpc(%Ctx{status: {:error, _}} = ctx, _name), do: ctx

  def cloakonnpc(%Ctx{} = ctx, name) do
    each_view_named(ctx, name, "cloakonnpc/2", &NpcSession.set_cloaked(&1, true))
  end

  @doc """
  Un-cloaks the calling NPC (rAthena `cloakoffnpcself` with no name). Targets
  `ctx.npc_gid`. The cloak is per player, so a detached ctx halts `:no_player`;
  a ctx with no `npc_gid` logs a warning and no-ops. In rAthena `cloakoffnpcself` is a
  per-player cloak targeted at the attached player; Aesir's single global
  `cloaked` flag collapses this to clearing the NPC's cloak.
  """
  @spec cloakoffnpcself(Ctx.t()) :: Ctx.t()
  def cloakoffnpcself(%Ctx{status: {:error, _}} = ctx), do: ctx
  def cloakoffnpcself(%Ctx{game_state: nil} = ctx), do: Ctx.halt(ctx, :no_player)
  def cloakoffnpcself(%Ctx{npc_gid: nil} = ctx), do: warn_no_npc_gid(ctx, "cloakoffnpcself/1")

  def cloakoffnpcself(%Ctx{npc_gid: gid} = ctx) do
    NpcSession.set_cloaked(gid, false)
    ctx
  end

  @doc """
  Un-cloaks every placement registered under `name` (rAthena
  `cloakoffnpcself("Name")` — the per-player target is dropped and the concern is
  collapsed to the global `cloaked` flag). An unresolved name logs a warning and
  no-ops; a detached ctx halts `:no_player`.
  """
  @spec cloakoffnpcself(Ctx.t(), String.t()) :: Ctx.t()
  def cloakoffnpcself(%Ctx{status: {:error, _}} = ctx, _name), do: ctx
  def cloakoffnpcself(%Ctx{game_state: nil} = ctx, _name), do: Ctx.halt(ctx, :no_player)

  def cloakoffnpcself(%Ctx{} = ctx, name) do
    each_view_named(ctx, name, "cloakoffnpcself/2", &NpcSession.set_cloaked(&1, false))
  end

  @spec dispatch_doevent(Ctx.t(), String.t(), String.t()) :: Ctx.t()
  defp dispatch_doevent(ctx, name, label) do
    case NpcRegistry.by_name(name) do
      [] ->
        Logger.warning("npc doevent: unknown name #{inspect(name)}")

      [{module, placement} | _rest] = entries ->
        warn_if_ambiguous(entries, name, "doevent/2")

        if label in module.events(),
          do:
            PlayerSession.queue_npc_event(
              ctx.session_pid,
              NpcRegistry.entity_id(placement),
              label
            ),
          else:
            Logger.warning("npc doevent: #{inspect(name)} has no handler for #{inspect(label)}")
    end

    ctx
  end

  @spec split_ref(String.t()) :: {:ok, String.t(), String.t()} | :error
  defp split_ref(ref) do
    case String.split(ref, "::", parts: 2) do
      [name, label] -> {:ok, name, label}
      _malformed -> :error
    end
  end

  defp room_gid_for(ctx, nil), do: ctx.npc_gid

  defp room_gid_for(_ctx, name) do
    case NpcRegistry.by_name(name) do
      [] ->
        Logger.warning("npc waiting room: unknown name #{inspect(name)}")
        nil

      [{_module, placement} | _] ->
        NpcRegistry.entity_id(placement)
    end
  end

  defp refire_if_due(gid) do
    case WaitingRoom.enable_event(gid) do
      {:ok, room} ->
        if WaitingRoom.fire_event?(room), do: NpcEvents.trigger(room.event_ref)

      :error ->
        :ok
    end
  end

  defp broadcast_room_info(gid) do
    with {:ok, room} <- WaitingRoom.get(gid),
         {:ok, {_module, %{map: map} = placement}} when map != nil <-
           NpcRegistry.module_for_unit(gid) do
      packet = %WaitingRoomInfo{
        room_id: gid,
        title: room.title,
        member_count: length(room.members),
        limit: room.limit,
        public: true,
        owner_gid: gid,
        owner_is_npc: true
      }

      Broadcast.to_in_range(placement.map, placement.x, placement.y, Config.view_range(), packet)
    else
      _not_found -> :ok
    end
  end

  defp broadcast_room_removed(gid) do
    case NpcRegistry.module_for_unit(gid) do
      {:ok, {_module, %Placement{map: nil}}} ->
        :ok

      {:ok, {_module, placement}} ->
        Broadcast.to_in_range(
          placement.map,
          placement.x,
          placement.y,
          Config.view_range(),
          %WaitingRoomRemoved{room_id: gid}
        )

      :error ->
        :ok
    end
  end

  defp warp_member(%WaitingRoom.Member{char_id: char_id}, map, x, y, zeny) do
    case UnitRegistry.get_player_pid(char_id) do
      {:ok, pid} -> PlayerSession.warp_with_fee(pid, map, x, y, zeny)
      {:error, :not_found} -> :ok
    end
  end

  defp kick_member(%WaitingRoom.Member{char_id: char_id}, room_gid) do
    case UnitRegistry.get_player_pid(char_id) do
      {:ok, pid} -> PlayerSession.kick_from_waiting_room(pid, room_gid)
      {:error, :not_found} -> :ok
    end
  end

  @spec each_named(Ctx.t(), String.t(), String.t(), (non_neg_integer() -> any())) :: Ctx.t()
  defp each_named(ctx, name, op, fun) do
    case NpcRegistry.by_name(name) do
      [] ->
        Logger.warning("npc #{op}: unknown name #{inspect(name)}")

      entries ->
        Enum.each(entries, fn {_module, placement} -> fun.(NpcRegistry.entity_id(placement)) end)
    end

    ctx
  end

  # The view-state commands also reach a warp portal by its name, as the
  # reference resolves any NPC by name; a warp has no timer or display
  # override, so the other named commands stay on script placements.
  @spec each_view_named(Ctx.t(), String.t(), String.t(), (non_neg_integer() -> any())) ::
          Ctx.t()
  defp each_view_named(ctx, name, op, fun) do
    npc_gids =
      Enum.map(NpcRegistry.by_name(name), fn {_module, p} -> NpcRegistry.entity_id(p) end)

    warp_gids = Enum.map(Warps.by_name(name), &Warp.Registry.entity_id/1)

    case npc_gids ++ warp_gids do
      [] -> Logger.warning("npc #{op}: unknown name #{inspect(name)}")
      gids -> Enum.each(gids, fun)
    end

    ctx
  end

  # The attach-flag forms of `initnpctimer`/`startnpctimer`: `name` nil is the
  # calling NPC. A zero flag is the plain form; a nonzero one needs the
  # script's player (`script_rid2sd`), without which nothing happens.
  defp timer_with_flag(ctx, name, 0, op, fun), do: plain_timer(ctx, name, op, &fun.(&1, nil))

  defp timer_with_flag(%Ctx{game_state: nil} = ctx, _name, _flag, op, _fun) do
    Logger.error("#{op}: player not attached")
    ctx
  end

  defp timer_with_flag(%Ctx{char_id: char_id} = ctx, name, _flag, op, fun),
    do: plain_timer(ctx, name, op, &fun.(&1, char_id))

  defp stop_with_flag(ctx, name, flag),
    do: plain_timer(ctx, name, "stopnpctimer", &NpcSession.stop_timer(&1, flag != 0))

  defp plain_timer(%Ctx{npc_gid: nil} = ctx, nil, op, _fun), do: warn_no_npc_gid(ctx, op)

  defp plain_timer(%Ctx{npc_gid: gid} = ctx, nil, _op, fun) do
    fun.(gid)
    ctx
  end

  defp plain_timer(ctx, name, op, fun), do: each_named(ctx, name, op, fun)

  @spec warn_if_ambiguous([NpcRegistry.entry()], String.t(), String.t()) :: :ok
  defp warn_if_ambiguous([_single], _name, _op), do: :ok

  defp warn_if_ambiguous(entries, name, op) do
    Logger.warning(
      "npc #{op}: #{inspect(name)} maps to #{length(entries)} placements, using the first"
    )
  end

  @spec warn_no_npc_gid(Ctx.t(), String.t()) :: Ctx.t()
  defp warn_no_npc_gid(ctx, op) do
    Logger.warning("npc #{op}: ctx has no npc_gid, no-op")
    ctx
  end

  defp resolve_mob(opts) do
    case {Keyword.get(opts, :mob_id), Keyword.get(opts, :mob_name)} do
      {id, _} when is_integer(id) and id < 0 -> {:ok, %{id: {:random, -1 - id}}}
      {id, _} when is_integer(id) -> MobManagement.get_mob_by_id(id)
      {_, name} when is_binary(name) -> MobManagement.get_mob_by_name(name)
      _ -> {:error, :mob_not_found}
    end
  end

  defp spawn_mob_at(%Ctx{} = ctx, mob_id, opts) do
    case summon_map(ctx, opts) do
      {:here, gs} ->
        do_summon(ctx, gs.map_name, Keyword.get(opts, :at, {gs.x, gs.y}), mob_id, opts)

      {:map, map} ->
        do_summon(ctx, map, Keyword.get(opts, :at, :random), mob_id, opts)

      :none ->
        ctx
    end
  end

  defp do_summon(ctx, map_name, at, mob_id, opts) do
    amount = Keyword.get(opts, :amount, 1)

    Enum.reduce(1..amount//1, ctx, fn _n, acc ->
      {x, y} = summon_coords(at, acc)

      spawn = fn id, spawn_opts ->
        spawn_opts = summon_source(spawn_opts, acc, x, y)
        Coordinator.summon_mob(map_name, id, x, y, spawn_opts)
      end

      _result = spawn_instance(mob_id, spawn, opts)
      acc
    end)
  end

  defp spawn_mob_area(%Ctx{} = ctx, mob_id, opts) do
    case summon_map(ctx, opts) do
      {:here, gs} -> do_summon_area(ctx, gs.map_name, mob_id, opts)
      {:map, map} -> do_summon_area(ctx, map, mob_id, opts)
      :none -> ctx
    end
  end

  # No `:map` or `"this"` means the attached player's map; with no player
  # attached there is no such map and nothing spawns.
  defp summon_map(%Ctx{game_state: gs}, opts) do
    case Keyword.get(opts, :map) do
      map when map in [nil, "this"] and is_nil(gs) -> :none
      map when map in [nil, "this"] -> {:here, gs}
      map -> {:map, map}
    end
  end

  defp do_summon_area(ctx, map_name, mob_id, opts) do
    area = Keyword.fetch!(opts, :area)
    amount = Keyword.get(opts, :amount, 1)

    Enum.reduce(1..amount//1, ctx, fn _n, acc ->
      _result = spawn_instance(mob_id, &Coordinator.summon_mob_area(map_name, &1, area, &2), opts)
      acc
    end)
  end

  # A random group draws its monster per instance; an empty draw spawns nothing.
  # Its monster starts aggressive under `dead_branch_active`.
  defp spawn_instance({:random, type}, spawn, opts) do
    case SummonGroups.pick(type) do
      0 -> {:error, :mob_not_found}
      mob_id -> spawn.(mob_id, summon_opts(opts, Config.dead_branch_active?()))
    end
  end

  defp spawn_instance(mob_id, spawn, opts), do: spawn.(mob_id, summon_opts(opts, false))

  # The coordinator reads a non-positive coordinate as "random walkable cell",
  # as in rAthena, so :random encodes as {0, 0}. For :near, it searches within
  # range 1 of the attached player and falls back to the player's own cell.
  defp summon_coords(:random, _ctx), do: {0, 0}
  defp summon_coords(:near, %Ctx{game_state: nil}), do: {0, 0}

  defp summon_coords(:near, %Ctx{game_state: gs}),
    do: Cell.random_traversable_near(gs.map_name, {gs.x, gs.y}, 1)

  defp summon_coords({x, y}, _ctx), do: {x, y}

  defp summon_source(opts, %Ctx{game_state: gs}, x, y)
       when not is_nil(gs) and (x < 0 or y < 0) do
    opts
    |> Keyword.put(:source_position, {gs.x, gs.y})
    |> Keyword.put(:source_map, gs.map_name)
  end

  defp summon_source(opts, _ctx, _x, _y), do: opts

  defp summon_opts(opts, aggressive?) do
    [aggressive: aggressive?]
    |> maybe_put_name(Keyword.get(opts, :name))
    |> maybe_put_event(Keyword.get(opts, :event))
  end

  defp maybe_put_name(base_opts, nil), do: base_opts
  defp maybe_put_name(base_opts, name), do: Keyword.put(base_opts, :name, to_string(name))

  defp maybe_put_event(base_opts, nil), do: base_opts

  defp maybe_put_event(base_opts, event) do
    case validate_event_ref(event) do
      {:ok, ref} ->
        Keyword.put(base_opts, :event, ref)

      :error ->
        Logger.warning("summon_mob: malformed event ref #{inspect(event)}, ignoring")
        base_opts
    end
  end

  # rAthena OnMyMobDead only ever targets "Name::OnLabel" — the bare-label
  # form some rAthena events accept is out of scope (design decision, Task 11).
  defp validate_event_ref(ref) do
    case split_ref(ref) do
      {:ok, name, label} when name != "" and label != "" -> {:ok, ref}
      _malformed -> :error
    end
  end
end
