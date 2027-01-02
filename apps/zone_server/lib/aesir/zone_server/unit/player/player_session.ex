defmodule Aesir.ZoneServer.Unit.Player.PlayerSession do
  @moduledoc """
  GenServer managing a single player's session.
  Each player gets their own process for fault isolation and concurrency.

  Restart is `:temporary`: a player session is bound to a live connection and a
  freshly loaded character. If it crashes there is no safe state to restart from
  (the in-memory game state is gone and the original args are stale), so instead
  the owning connection is torn down and the client must reconnect.
  """

  use GenServer, restart: :temporary

  import Aesir.ZoneServer.Unit.Player.Handoff, only: [redirected?: 1]

  require Logger

  alias Aesir.Commons.Auth
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.ItemVanished
  alias Aesir.Net.SkillUnitDespawn
  alias Aesir.Net.VendingBuy
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Gm.Movement, as: GmMovement
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Navigation.Target
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler, as: HomunculusCommandHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.MovementHandler, as: HomunculusMovementHandler
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Pet.Handlers.CommandHandler, as: PetCommandHandler
  alias Aesir.ZoneServer.Unit.Pet.Handlers.LifecycleHandler, as: PetLifecycleHandler
  alias Aesir.ZoneServer.Unit.Player.Costumes
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.GuildSync
  alias Aesir.ZoneServer.Unit.Player.Handlers.CartHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipProcHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ExperienceHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FalconHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FameHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.LootHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MountHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NaturalHealHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NavigationHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcEventQueue
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcOwnerEventHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcTimerHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PickupHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.RentalExpiry
  alias Aesir.ZoneServer.Unit.Player.Handlers.SanctionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillTextInputHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SpiritExchangeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SpiritSphereHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatsManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.TradeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VisibilityHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WaitingRoomHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarmthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.Logout
  alias Aesir.ZoneServer.Unit.Player.PartySync
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PvpScore
  alias Aesir.ZoneServer.Unit.Player.QuestInfoView
  alias Aesir.ZoneServer.Unit.Player.QuestPersistence
  alias Aesir.ZoneServer.Unit.Player.Relay
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # The reference's natural regeneration tick interval (ms).
  @natural_heal_interval 500
  @rental_expiry_interval 10_000
  @linger_ms 10_000
  # An arrival takes over within this time of its start or not at all. Its caller
  # waits 1 s longer, so it hears of every one that did.
  @import_ms 34_000
  # How long a logout waits for an `OnTimerQuit` label before killing it, as
  # boot waits for `OnInit` (`Npc.Events.run_on_init/1`).
  @timer_quit_timeout_ms 5_000

  @doc """
  Claims the character before initialization and holds it through logout cleanup,
  even after the player row has been removed from the unit registry.
  """
  def start_link(args) do
    id = if args[:handoff], do: args[:char_id], else: args[:character].id
    key = {:player_session, id}

    GenServer.start_link(__MODULE__, args,
      name: {:via, Registry, {Aesir.ZoneServer.ProcessRegistry, key}}
    )
  end

  @doc "Waits behind the import and returns the cell for the arriving client."
  @spec await_import(pid()) ::
          {:ok, {String.t(), integer(), integer()}} | {:error, :handoff_failed}
  def await_import(pid) do
    GenServer.call(pid, :await_import, @import_ms + 1_000)
  catch
    :exit, _ -> {:error, :handoff_failed}
  end

  @doc """
  Arms the first natural-heal and rental-expiry ticks of the calling session;
  each tick re-arms itself. Called once, when the player first enters the map.
  """
  @spec start_upkeep_ticks() :: :ok
  def start_upkeep_ticks do
    SessionTimers.send_after(:natural_heal_tick, @natural_heal_interval)
    SessionTimers.send_after(:rental_expiry_tick, @rental_expiry_interval)
    :ok
  end

  @doc "Applies equipment vanish as nonlethal max-HP/SP percentage loss."
  @spec apply_vanish(pid(), non_neg_integer(), non_neg_integer(), Ref.t()) :: :ok
  def apply_vanish(pid, hp_percent, sp_percent, source) do
    GenServer.cast(pid, {:unit, {:apply_vanish, hp_percent, sp_percent, source}})
  end

  @doc "Queues one Union debit against the HP in the owning session."
  @spec fusion_loss(pid(), atom()) :: :ok
  def fusion_loss(pid, target_type) when pid == self() do
    # Finish this swing before queued actions can change HP. The one-shot
    # alias retires on delivery, preserving order among multiple charges.
    :erlang.send(:erlang.alias([:priority, :reply]), {:fusion_loss, target_type}, [:priority])
  end

  def fusion_loss(pid, target_type) do
    send(pid, {:fusion_loss, target_type})
    :ok
  end

  @doc """
  Applies passive, nonlethal HP loss: at most down to 1 HP, without the damage
  notification, cast interruption or death an attack's damage triggers.
  """
  @spec apply_passive_hp_loss(pid(), pos_integer()) :: :ok
  def apply_passive_hp_loss(pid, amount) do
    GenServer.cast(pid, {:unit, {:apply_passive_hp_loss, amount}})
  end

  @doc "Applies coma through this player's owning session."
  @spec apply_coma(pid(), Ref.t() | integer() | nil) :: :ok
  def apply_coma(pid, source), do: apply_coma(pid, source, %{})

  @doc "Applies a coma hit with its prepared hit metadata through the owning session."
  @spec apply_coma(pid(), Ref.t() | integer() | nil, map()) :: :ok
  def apply_coma(pid, source, metadata) do
    GenServer.cast(pid, {:unit, {:apply_coma, source, metadata}})
  end

  @doc """
  Sends a packet to this player.
  """
  def send_packet(pid, packet) do
    GenServer.cast(pid, {:send_packet, packet})
  end

  @doc """
  Applies combat damage to this player, updating HP and handling death.
  """
  @spec apply_damage(pid(), integer(), Ref.t() | integer() | nil) :: :ok
  def apply_damage(pid, damage, attacker_id \\ nil) do
    apply_damage(pid, damage, attacker_id, %{})
  end

  @doc "Applies damage with prepared hit metadata in the player's owning handler."
  @spec apply_damage(pid(), integer(), Ref.t() | integer() | nil, map()) :: :ok
  def apply_damage(pid, damage, attacker_id, metadata) do
    GenServer.cast(pid, {:unit, {:apply_damage, damage, attacker_id, metadata}})
  end

  @doc """
  Notifies this player that a skill hit landed, so plagiarism recording can run.
  Separate from `apply_damage/3` to keep the damage path's contract unchanged.
  """
  def record_skill_hit(pid, skill_id, skill_level) do
    GenServer.cast(pid, {:unit, {:record_skill_hit, skill_id, skill_level}})
  end

  @doc """
  Drains SP from this player (fire-and-forget), clamping at zero.

  Used by SP-costing status effects such as Energy Coat.
  """
  @spec consume_sp(pid(), non_neg_integer()) :: :ok
  def consume_sp(pid, amount) do
    GenServer.cast(pid, {:unit, {:drain_sp, amount}})
  end

  @doc """
  Debits an Energy Coat charge of `amount` SP the coat's `generation` claimed,
  fire-and-forget, recording it in the published SP so later charges see it.
  """
  @spec debit_energy_coat(pid(), pos_integer(), pos_integer()) :: :ok
  def debit_energy_coat(pid, generation, amount),
    do: GenServer.cast(pid, {:unit, {:energy_coat_debit, generation, amount}})

  @doc "Sets this player's Encore memory, as an ensemble partner does."
  @spec remember_song(pid(), integer(), pos_integer()) :: :ok
  def remember_song(pid, skill_id, level) do
    GenServer.cast(pid, {:skill, {:remember_song, skill_id, level}})
  end

  @spec summon_spirit_sphere(pid(), pos_integer(), pos_integer()) :: :ok
  def summon_spirit_sphere(pid, duration, cap \\ 5) do
    GenServer.cast(pid, {:skill, {:summon_spirit_sphere, duration, cap}})
  end

  @doc """
  Attempts to deduct SP synchronously without allowing an insufficient balance
  to underflow.
  """
  @spec try_consume_sp(pid(), non_neg_integer()) ::
          :ok | {:error, :insufficient_sp | :target_unavailable}
  def try_consume_sp(pid, amount), do: call_session(pid, {:unit, {:try_consume_sp, amount}})

  @doc """
  Charges this player a ticking status's SP upkeep, fire-and-forget; see
  `Aesir.ZoneServer.Mmo.StatusEffect.Upkeep`.
  """
  @spec pay_status_upkeep(pid(), atom(), pos_integer(), pos_integer()) :: :ok
  def pay_status_upkeep(pid, status_id, generation, cost),
    do: GenServer.cast(pid, {:unit, {:status_upkeep, status_id, generation, cost}})

  @doc """
  Tells this player a normal attack was aimed at it while it held the Kaahi of
  `generation`, fire-and-forget. `reserved` is the Energy Coat generation and SP
  the attacker counted the payment under; see `HealthHandler.settle_kaahi/3`.
  """
  @spec kaahi(pid(), generation :: pos_integer(), reserved :: Stats.debits()) :: :ok
  def kaahi(pid, generation, reserved),
    do: GenServer.cast(pid, {:unit, {:kaahi, generation, reserved}})

  @doc """
  Attempts to deduct an HP and SP upkeep together, all or nothing; the HP
  charge never kills.
  """
  @spec try_consume_vitals(pid(), hp: non_neg_integer(), sp: non_neg_integer()) ::
          :ok | {:error, :insufficient | :target_unavailable}
  def try_consume_vitals(pid, opts), do: call_session(pid, {:unit, {:try_consume_vitals, opts}})

  @doc """
  Revives this target session in place at a percentage of its maximum HP.
  """
  @spec resurrect(pid(), integer(), pos_integer()) ::
          :ok
          | {:error,
             :stale_target | :invalid_hp_percent | :source_unavailable | :target_unavailable}
  def resurrect(pid, source_id, hp_percent) do
    call_session(pid, {:unit, {:resurrect, source_id, hp_percent}})
  end

  defp call_session(pid, message) do
    GenServer.call(pid, message)
  catch
    :exit, _reason -> {:error, :target_unavailable}
  end

  @doc """
  Restores SP to this player (fire-and-forget), clamping at max SP.

  Used by SP-gaining status effects such as Magic Rod.
  """
  @spec restore_sp(pid(), non_neg_integer()) :: :ok
  def restore_sp(pid, amount) do
    GenServer.cast(pid, {:unit, {:restore_sp, amount}})
  end

  @doc """
  Restores a percentage of this player's max HP and SP (fire-and-forget) and
  shows Heal's number from `source_id` with the amount regained.
  """
  @spec percent_restore(pid(), pos_integer(), pos_integer(), non_neg_integer()) :: :ok
  def percent_restore(pid, hp_rate, sp_rate, source_id),
    do: GenServer.cast(pid, {:unit, {:percent_restore, hp_rate, sp_rate, source_id}})

  @doc """
  Cancels the player's in-flight cast, if any. Fire-and-forget, so two players
  interrupting each other can never deadlock; a player with no cast is unchanged.
  """
  @spec interrupt_cast(pid()) :: :ok
  def interrupt_cast(pid), do: GenServer.cast(pid, {:skill, :interrupt})

  @doc """
  Cancels the player's in-flight cast only when it could be cut short by
  damage (a landed Provoke): the skill must be cancelable and no cast-protection
  equipment may hold it. Fire-and-forget; a player with no cast is unchanged.
  """
  @spec interrupt_cancelable_cast(pid()) :: :ok
  def interrupt_cancelable_cast(pid), do: GenServer.cast(pid, {:skill, :interrupt_cancelable})

  @doc """
  Takes `amount` HP from this player without any source, damage reaction or
  kill: a no-op unless `amount` is below current HP. Fire-and-forget.
  """
  @spec zap_hp(pid(), pos_integer()) :: :ok
  def zap_hp(pid, amount), do: GenServer.cast(pid, {:unit, {:zap_hp, amount}})

  @doc "Sets this player's HP/SP to absolute values in the owning session."
  @spec set_vitals(pid(), keyword()) :: :ok
  def set_vitals(pid, opts), do: GenServer.cast(pid, {:unit, {:set_vitals, opts}})

  @doc "Makes this player sit if their current action state permits it."
  @spec sit(pid()) :: :ok
  def sit(pid), do: GenServer.cast(pid, {:action, :sit})

  @doc "Stands a protected player when Devotion redirects a hit before it lands."
  @spec stand_on_damage(pid()) :: :ok
  def stand_on_damage(pid), do: GenServer.cast(pid, {:action, :stand_on_damage})

  @doc "Stands this player up if seated, whatever keeps it seated (Guard's block)."
  @spec force_stand(pid()) :: :ok
  def force_stand(pid), do: GenServer.cast(pid, {:action, :force_stand})

  @doc """
  Grants or ends this player's TaeKwon rest, as a neighbor's sit or stand
  settled it (`SitHandler.handle_rest/2`).
  """
  @spec settle_taekwon_rest(pid(), :grant | :end) :: :ok
  def settle_taekwon_rest(pid, change),
    do: GenServer.cast(pid, {:action, {:taekwon_rest, change}})

  @doc "Gives this player a skill's walk delay of `duration` ms (Guard's block)."
  @spec walk_delay(pid(), pos_integer()) :: :ok
  def walk_delay(pid, duration), do: GenServer.cast(pid, {:movement, {:walk_delay, duration}})

  @doc "Arms the attack and skill delays of a hit this player parried."
  @spec parry(pid()) :: :ok
  def parry(pid), do: GenServer.cast(pid, {:combat, :parry})

  @doc """
  Settles this player's Tumbling block of a hit by `attacker` at monotonic
  time `at`: stands it up if seated, then arms Flying Kick against `attacker`.
  """
  @spec tumble_block(pid(), Ref.t() | nil, integer()) :: :ok
  def tumble_block(pid, attacker, at),
    do: GenServer.cast(pid, {:combat, {:tumble_block, attacker, at}})

  @doc """
  Runs an attached NPC event for this player session on `module`'s `gid`
  (currently only `Map.Coordinator`'s OnMyMobDead owner-event dispatch, fired
  when a mob tagged with `event:` dies to this player). The event carries the
  NPC session it is for, as this player can move to another node before it runs.
  """
  @spec run_attached_event(pid(), module(), non_neg_integer(), String.t()) :: :ok
  def run_attached_event(pid, module, gid, label) do
    npc_pid = NpcSession.ensure_started(gid)
    GenServer.cast(pid, {:npc, {:run_attached_event, module, gid, label, npc_pid}})
  end

  @doc """
  Arms this player's attached NPC timer slot for `gid` from the NPC's stored
  timer value `from_ms`.
  Called by the NPC's own `Npc.Session`, whose pid the slot keeps.
  """
  @spec npc_timer_start(pid(), non_neg_integer(), integer()) :: :ok
  def npc_timer_start(pid, gid, from_ms) do
    GenServer.cast(pid, {:npc, {:timer_start, gid, from_ms, self()}})
  end

  @doc "Cancels this player's NPC timer slot."
  @spec npc_timer_stop(pid()) :: :ok
  def npc_timer_stop(pid), do: GenServer.cast(pid, {:npc, :timer_stop})

  @doc """
  Gets the current player state.
  """
  def get_state(pid) do
    GenServer.call(pid, :get_state)
  end

  @doc """
  Handles player disconnect.
  """
  def disconnect(pid) do
    GenServer.stop(pid, :normal)
  end

  @doc """
  Ends this player's session as a closed connection does, without waiting. An
  ordinary message, so a session the player left passes it on.
  """
  @spec end_session(pid()) :: :ok
  def end_session(pid) do
    send(pid, :connection_closed)
    :ok
  end

  @doc """
  Halts the player where it stands, walking or not, and fixes its position for
  itself and nearby clients (a status's forced stop).
  """
  @spec force_stop(pid()) :: :ok
  def force_stop(pid), do: GenServer.cast(pid, {:movement, :force_stop})

  @doc "Starts the player running for the Running it just started to hold."
  @spec run(pid()) :: :ok
  def run(pid), do: GenServer.cast(pid, {:movement, :run})

  @doc "Tells the player that its Running `generation` ended."
  @spec run_ended(pid(), pos_integer()) :: :ok
  def run_ended(pid, generation), do: GenServer.cast(pid, {:movement, {:run_ended, generation}})

  @doc """
  Recalculates all stats and synchronizes with client.

  ## Parameters
  - pid: The process ID of the player session
  - sync: Whether to wait for the recalculation to complete (defaults to true)

  When sync is true, uses call which waits for the stats to be recalculated.
  When sync is false, uses cast which doesn't wait (more efficient for background updates).
  """
  def recalculate_stats(pid, sync \\ true)

  def recalculate_stats(pid, true) do
    GenServer.call(pid, {:stats, :recalculate})
  end

  def recalculate_stats(pid, false) do
    GenServer.cast(pid, {:stats, :recalculate})
    :ok
  end

  @doc """
  Gets the current Stats struct.
  """
  def get_current_stats(pid) do
    GenServer.call(pid, {:stats, :get_current_stats})
  end

  @doc """
  Adds base levels to this player (e.g. `@baselevelup`), clamped to the job's
  max base level.
  """
  @spec add_base_level(pid(), pos_integer()) :: :ok
  def add_base_level(pid, amount) do
    GenServer.cast(pid, {:progression, {:add_base_level, amount}})
  end

  @doc """
  Adds job levels to this player (e.g. `@joblevelup`), clamped to the job's
  max job level.
  """
  @spec add_job_level(pid(), pos_integer()) :: :ok
  def add_job_level(pid, amount) do
    GenServer.cast(pid, {:progression, {:add_job_level, amount}})
  end

  @doc "Requests that the player erase their deaths and regain any no-death bonus."
  @spec clear_death_count(pid()) :: :ok
  def clear_death_count(pid), do: GenServer.cast(pid, {:progression, :clear_death_count})

  @doc """
  Toggles this player's Peco-Peco mount for the GM `@mount` testing tool:
  dismounts if mounted, otherwise force-mounts bypassing the `KN_RIDING`
  learned gate (the alive/already-mounted gates still apply).
  """
  @spec gm_toggle_mount(pid()) :: :ok
  def gm_toggle_mount(pid) do
    GenServer.cast(pid, {:mount, :gm_toggle})
  end

  @doc "Turns the player's act delay and cooldown refusal notices on or off (`@showdelay`)."
  @spec toggle_show_delay(pid()) :: :ok
  def toggle_show_delay(pid) do
    GenServer.cast(pid, {:skill, :toggle_show_delay})
  end

  @doc "Toggles attack immunity in this player's session."
  @spec toggle_attack_immune(pid()) :: :ok
  def toggle_attack_immune(pid) do
    GenServer.cast(pid, {:skill, :toggle_attack_immune})
  end

  @doc """
  Applies a status effect to the player.
  Delegates to the StatusEffect.Interpreter and triggers stats recalculation.

  ## Parameters
  - pid: Player session process ID
  - status_id: The status effect ID
  - status_params: Keyword list containing status parameters

  ## Returns
  :ok | {:error, atom()}
  """
  def apply_status(pid, status_id, status_params \\ []) do
    GenServer.call(pid, {:status, {:apply_status, status_id, status_params}})
  end

  @doc """
  Removes a status effect from the player.
  Delegates to the StatusEffect.Interpreter and triggers stats recalculation.
  """
  def remove_status(pid, status_id) do
    GenServer.call(pid, {:status, {:remove_status, status_id}})
  end

  @doc """
  Checks if a player has a specific status effect.
  """
  def has_status?(pid, status_id) do
    GenServer.call(pid, {:status, {:has_status, status_id}})
  end

  @doc "Delivers a pending trade request to this player's session."
  @spec deliver_trade_request(pid(), map()) :: :ok | {:error, atom()}
  def deliver_trade_request(pid, invite) do
    GenServer.call(pid, {:trade_call, {:deliver_request, invite}})
  end

  @doc "Re-validates and starts an accepted trade in the requester's session."
  @spec trade_accept(pid(), map()) :: :ok | {:error, atom()}
  def trade_accept(pid, acceptor) do
    GenServer.call(pid, {:trade_call, {:accept, acceptor}})
  end

  @doc "Notifies this player that `about_char_id` entered their view range."
  @spec notify_entered_view(pid(), non_neg_integer()) :: :ok
  def notify_entered_view(pid, about_char_id) do
    GenServer.cast(pid, {:visibility, {:player_entered_view, about_char_id}})
  end

  @doc """
  Notifies this player that `about_char_id` (account `about_account_id`) left
  their view range.
  """
  @spec notify_left_view(pid(), non_neg_integer(), non_neg_integer()) :: :ok
  def notify_left_view(pid, about_char_id, about_account_id) do
    GenServer.cast(pid, {:visibility, {:player_left_view, about_char_id, about_account_id}})
  end

  @doc "Grants mob-kill base EXP to this owner's exact active Homunculus."
  @spec gain_homunculus_exp(pid(), pos_integer(), non_neg_integer(), String.t()) :: :ok
  def gain_homunculus_exp(owner_pid, gid, base_exp, mob_map) do
    GenServer.cast(owner_pid, {:homunculus, {:gain_exp, gid, base_exp, mob_map}})
  end

  @doc "Requests offensive knockback of this owner's exact active Homunculus endpoint."
  @spec knockback_homunculus(
          pid(),
          pos_integer(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: :ok
  def knockback_homunculus(owner_pid, gid, expected_x, expected_y, map_name, x, y) do
    GenServer.cast(
      owner_pid,
      {:homunculus, {:knockback, gid, expected_x, expected_y, map_name, x, y}}
    )
  end

  @doc "Applies nonlethal equipment HP and SP vanish to the owner's Homunculus `gid`."
  @spec vanish_homunculus(pid(), pos_integer(), non_neg_integer(), non_neg_integer(), Ref.t()) ::
          :ok
  def vanish_homunculus(owner_pid, gid, hp_percent, sp_percent, source) do
    event = {:apply_vanish, gid, hp_percent, sp_percent, source}
    GenServer.cast(owner_pid, {:homunculus, event})
  end

  @doc "Gives the owner's Homunculus `gid` a skill's walk delay of `duration` ms."
  @spec delay_homunculus_walk(pid(), pos_integer(), pos_integer()) :: :ok
  def delay_homunculus_walk(owner_pid, gid, duration),
    do: GenServer.cast(owner_pid, {:homunculus, {:walk_delay, gid, duration}})

  @doc "Halts this owner's exact active Homunculus where it stands (a forced stop)."
  @spec force_stop_homunculus(pid(), pos_integer()) :: :ok
  def force_stop_homunculus(owner_pid, gid),
    do: GenServer.cast(owner_pid, {:homunculus, {:force_stop, gid}})

  @doc "Turns this owner's exact active Homunculus to `dir` where it stands."
  @spec turn_homunculus(pid(), pos_integer(), 0..7) :: :ok
  def turn_homunculus(owner_pid, gid, dir),
    do: GenServer.cast(owner_pid, {:homunculus, {:turn, gid, dir}})

  @doc "Requests displacement of this owner's exact active Homunculus endpoint."
  @spec displace_homunculus(
          pid(),
          pos_integer(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: :ok
  def displace_homunculus(owner_pid, gid, expected_x, expected_y, map_name, x, y) do
    GenServer.cast(
      owner_pid,
      {:homunculus, {:displace, gid, expected_x, expected_y, map_name, x, y}}
    )
  end

  @doc "Requests a warp of this owner's exact active Homunculus endpoint."
  @spec warp_homunculus(
          pid(),
          pos_integer(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: :ok
  def warp_homunculus(owner_pid, gid, expected_x, expected_y, map_name, x, y) do
    GenServer.cast(
      owner_pid,
      {:homunculus, {:warp, gid, expected_x, expected_y, map_name, x, y}}
    )
  end

  @doc "Notifies this player that a Homunculus entered their view range."
  @spec notify_homunculus_entered_view(pid(), pos_integer()) :: :ok
  def notify_homunculus_entered_view(pid, gid) do
    GenServer.cast(pid, {:visibility, {:homunculus_entered_view, gid}})
  end

  @doc "Notifies this player that a Homunculus left their view range."
  @spec notify_homunculus_left_view(pid(), pos_integer()) :: :ok
  def notify_homunculus_left_view(pid, gid) do
    GenServer.cast(pid, {:visibility, {:homunculus_left_view, gid}})
  end

  @doc "Notifies this player that a visible Homunculus died."
  @spec notify_homunculus_died(pid(), pos_integer()) :: :ok
  def notify_homunculus_died(pid, gid) do
    GenServer.cast(pid, {:visibility, {:homunculus_died, gid}})
  end

  @doc "Notifies this player that a Homunculus vanished with `reason` (a `DespawnReason`)."
  @spec notify_homunculus_vanished(pid(), pos_integer(), non_neg_integer()) :: :ok
  def notify_homunculus_vanished(pid, gid, reason) do
    GenServer.cast(pid, {:visibility, {:homunculus_vanished, gid, reason}})
  end

  @doc "Notifies this player that a pet entered their view range."
  @spec notify_pet_entered_view(pid(), pos_integer()) :: :ok
  def notify_pet_entered_view(pid, gid),
    do: GenServer.cast(pid, {:visibility, {:pet_entered_view, gid}})

  @doc "Notifies this player that a pet left their view range."
  @spec notify_pet_left_view(pid(), pos_integer()) :: :ok
  def notify_pet_left_view(pid, gid),
    do: GenServer.cast(pid, {:visibility, {:pet_left_view, gid}})

  @doc "Notifies this player that a pet vanished with `reason` (a `DespawnReason`)."
  @spec notify_pet_vanished(pid(), pos_integer(), non_neg_integer()) :: :ok
  def notify_pet_vanished(pid, gid, reason),
    do: GenServer.cast(pid, {:visibility, {:pet_vanished, gid, reason}})

  @doc "Warps this player to `{x, y}` on `map_name`."
  @spec warp(pid(), String.t(), integer(), integer()) :: :ok
  def warp(pid, map_name, x, y) do
    GenServer.cast(pid, {:movement, {:warp, map_name, x, y}})
  end

  @doc "Queues a castle ejection for authoritative validation by this player session."
  @spec eject_from_castle(pid(), non_neg_integer(), String.t(), non_neg_integer()) :: :ok
  def eject_from_castle(pid, castle_id, source_map, capture_epoch) do
    GenServer.cast(pid, {:movement, {:castle_ejection, castle_id, source_map, capture_epoch}})
  end

  @doc """
  Warps this player after collecting `zeny` as an entry fee — the
  `warpwaitingpc` path. `map_name` may be a map name, `:random` (a random cell
  on the player's current map), or `:save_point`.
  """
  @spec warp_with_fee(
          pid(),
          String.t() | :random | :save_point,
          integer(),
          integer(),
          non_neg_integer()
        ) ::
          :ok
  def warp_with_fee(pid, map_name, x, y, zeny) do
    GenServer.cast(pid, {:movement, {:warp_with_fee, map_name, x, y, zeny}})
  end

  @doc """
  Clears this player's waiting-room binding when an NPC kicks them or deletes
  the room. The cast is gid-validated: a binding that no longer matches
  `room_gid` is left untouched.
  """
  @spec kick_from_waiting_room(pid(), non_neg_integer()) :: :ok
  def kick_from_waiting_room(pid, room_gid) do
    GenServer.cast(pid, {:waiting_room, {:kick, room_gid}})
  end

  @doc "Gives `amount` of `item_def` to this player's inventory."
  @spec give_item(pid(), ItemDefinition.t(), pos_integer()) :: :ok
  def give_item(pid, item_def, amount) do
    GenServer.cast(pid, {:inventory, {:give_item, item_def, amount}})
  end

  @spec give_item(pid(), ItemDefinition.t(), pos_integer(), keyword()) :: :ok
  def give_item(pid, item_def, amount, opts) do
    GenServer.cast(pid, {:inventory, {:give_item, item_def, amount, opts}})
  end

  @doc """
  Removes the Crystal Fragment a soul link claimed under `generation`
  (`SoulLink.claim_fragment/1`), fire-and-forget.
  """
  @spec consume_link_fragment(pid(), generation :: pos_integer()) :: :ok
  def consume_link_fragment(pid, generation) do
    GenServer.cast(pid, {:inventory, {:consume_link_fragment, generation}})
  end

  @doc """
  Applies a successful equipment break to this player. A `:weapon` break
  affects every weapon held in either hand.
  """
  @spec break_equip(pid(), atom()) :: :ok
  def break_equip(pid, slot) do
    GenServer.cast(pid, {:inventory, {:break_equip, slot}})
  end

  @doc """
  Asks this player to undergo a landed Divest roll over `slots`: each worn,
  unprotected piece is force-unequipped and its Divest status applied. `opts`
  carries the status options and the outcome report (see
  `StripCommon.report_outcome/2`).
  """
  @spec strip_equip(pid(), [atom()], keyword()) :: :ok
  def strip_equip(pid, slots, opts) do
    GenServer.cast(pid, {:equipment, {:strip, slots, opts}})
  end

  @doc """
  Asks this player to consume `qty` units of its equipped ammunition that a
  deleted ground group deferred (Desperado). A stack that is gone or shorter
  than `qty` is left untouched.
  """
  @spec settle_deferred_ammo(pid(), pos_integer()) :: :ok
  def settle_deferred_ammo(pid, qty),
    do: GenServer.cast(pid, {:skill, {:settle_deferred_ammo, qty}})

  @doc """
  Re-runs the touch check of the cell this player stood on (`{map, x, y}`) when
  an OnTouch status ended there; skipped while a warp is pending, once it has
  moved on, or when it is dead.
  """
  @spec recheck_touch(pid(), {String.t(), integer(), integer()}) :: :ok
  def recheck_touch(pid, position),
    do: GenServer.cast(pid, {:movement, {:recheck_touch, position}})

  @doc """
  Checks only the NPC or warp `gid` enabled, unhidden or uncloaked over
  this player, even if NPC clicks are blocked. Skipped like `recheck_touch/2`.
  """
  @spec recheck_touch(pid(), {String.t(), integer(), integer()}, non_neg_integer()) :: :ok
  def recheck_touch(pid, position, gid),
    do: GenServer.cast(pid, {:movement, {:recheck_touch, position, gid}})

  @doc """
  Runs `label` on `gid` as an attached NPC event for this player, or queues
  it behind the script holding the player (`doevent`). It carries the NPC
  session it is for, as `run_attached_event/4` does.
  """
  @spec queue_npc_event(pid(), non_neg_integer(), String.t()) :: :ok
  def queue_npc_event(pid, gid, label),
    do: GenServer.cast(pid, {:npc, {:queue_event, gid, label, NpcSession.ensure_started(gid)}})

  @doc """
  Offers this player the `OnTouch_` of `gid`, whose previous toucher left its
  area. `excluded` holds the players already ruled out for this handoff.
  """
  @spec touch_handoff(pid(), non_neg_integer(), MapSet.t()) :: :ok
  def touch_handoff(pid, gid, excluded),
    do: GenServer.cast(pid, {:npc, {:touch_handoff, gid, excluded}})

  @doc "Stops this player's attack: a stop-attacking status started on it."
  @spec stop_attack(pid()) :: :ok
  def stop_attack(pid), do: GenServer.cast(pid, {:combat, :stop_attack})

  @doc "Force-unequips `slot` without applying a status (a failed Sage endow)."
  @spec unequip_slot(pid(), atom()) :: :ok
  def unequip_slot(pid, slot) do
    GenServer.cast(pid, {:equipment, {:unequip_slot, slot}})
  end

  @doc "Repairs one broken inventory row through its owning player session."
  @spec repair_item(pid(), non_neg_integer()) :: :ok | {:error, term()}
  def repair_item(pid, index) do
    call_session(pid, {:inventory, {:repair_item, index}})
  end

  @doc "Repairs every broken item in this player's inventory at no cost."
  @spec repair_all(pid()) :: :ok
  def repair_all(pid) do
    GenServer.cast(pid, {:inventory, :repair_all})
  end

  @doc "Credits Zeny through the recipient's session for the GM `@zeny` command."
  @spec grant_zeny(pid(), pos_integer()) :: :ok
  def grant_zeny(pid, amount) do
    GenServer.cast(pid, {:npc, {:credit_zeny, amount}})
  end

  @doc "Applies a script DSL state-mutating `op` through the single-writer session."
  @spec script_apply(pid(), ScriptEffectHandler.op()) :: ScriptEffectHandler.reply()
  def script_apply(pid, op) do
    GenServer.call(pid, {:npc, {:script_apply, op}})
  end

  @doc """
  Applies `op` as `script_apply/2` does, without waiting: `on_result` runs with
  the reply in this player's session.
  """
  @spec script_apply(
          pid(),
          ScriptEffectHandler.op(),
          (ScriptEffectHandler.reply() -> :ok)
        ) :: :ok
  def script_apply(pid, op, on_result),
    do: GenServer.cast(pid, {:npc, {:script_apply, op, on_result}})

  @doc """
  Frees this player from the script `interaction_pid` runs, which detached it
  (`sleep`) and goes on without the player. A session that is gone has
  nothing to free.
  """
  @spec detach_script(pid(), pid()) :: :ok | {:error, :target_unavailable}
  def detach_script(pid, interaction_pid) do
    call_session(pid, {:npc, {:detach_script, interaction_pid}})
  end

  @doc """
  Attaches the script `interaction_pid` runs (its dialogs keyed by `gid`) to
  this player, taking over the dialog holding them (`attachrid`, a `sleep2`
  waking up). Without `force?` a player held by a script refuses with
  `:busy`. Answers once attached, which waits while the holding script runs
  between two waits (`Handlers.NpcInteractionHandler.handle_attach_script/5`),
  with the player's snapshot and connection. A session that is gone answers
  `{:error, :target_unavailable}`.
  """
  @spec attach_script(pid(), pid(), non_neg_integer(), boolean()) ::
          {:ok, %{game_state: PlayerState.t(), connection_pid: pid()}}
          | :busy
          | {:error, :target_unavailable}
  def attach_script(pid, interaction_pid, gid, force?) do
    GenServer.call(pid, {:npc, {:attach_script, interaction_pid, gid, force?}}, :infinity)
  catch
    :exit, _reason -> {:error, :target_unavailable}
  end

  @doc """
  Tells this player's session that the script `interaction_pid` runs is about
  to wait for the player, so the dialogs that script took over are lost (see
  `Handlers.NpcInteractionHandler.script_paused/2`).
  """
  @spec script_paused(pid(), pid()) :: :ok
  def script_paused(pid, interaction_pid) do
    GenServer.cast(pid, {:npc, {:script_paused, interaction_pid}})
  end

  @doc """
  Settles a checkout in this higher-id seller session while the calling buyer
  stays parked with its `buyer` snapshot; replies with the buyer's delta. A
  seller session that is gone answers `{:error, :not_open}`.
  """
  @spec vending_purchase(pid(), PlayerState.t(), String.t(), [VendingBuy.t()]) ::
          {:ok, VendingHandler.buyer_delta()} | {:error, atom()}
  def vending_purchase(pid, buyer, shop_id, rows) do
    vending_call(pid, {:vending, {:vending_purchase, buyer, shop_id, rows}})
  end

  @doc """
  Invites this lower-id seller session to settle the higher-id buyer's checkout
  `request_id` by calling back into `buyer_pid` with its own snapshot.
  """
  @spec vending_purchase_invite(pid(), pid(), pos_integer()) :: :ok
  def vending_purchase_invite(pid, buyer_pid, request_id) do
    GenServer.cast(pid, {:vending, {:purchase_invite, buyer_pid, request_id}})
  end

  @doc """
  Settles this higher-id buyer's invited checkout while the calling seller
  stays parked with its `seller` snapshot; replies with the seller's outcome.
  """
  @spec vending_settle(pid(), pos_integer(), PlayerState.t()) ::
          {:ok, VendingHandler.seller_outcome()} | {:error, atom()}
  def vending_settle(pid, request_id, seller) do
    vending_call(pid, {:vending, {:settle_purchase, request_id, seller}})
  end

  # A vanished peer settles nothing. A timeout still crashes the caller, whose
  # restart reloads the durable state the peer may yet have committed.
  defp vending_call(pid, message) do
    GenServer.call(pid, message)
  catch
    :exit, {:timeout, _call} = reason -> exit(reason)
    :exit, _gone -> {:error, :not_open}
  end

  @doc "Starts server-authoritative navigation for this player."
  @spec start_navigation(pid(), Target.t(), keyword()) :: :ok
  def start_navigation(pid, target, opts \\ []) do
    GenServer.cast(pid, {:navigation, {:start, target, opts}})
  end

  @doc "Forwards a decoded client `message` to this player's session for routing."
  @spec deliver_message(pid(), struct()) :: :ok
  def deliver_message(pid, message) do
    if Metrics.enabled?() and node(pid) == node() do
      send(pid, {:message, message, System.monotonic_time()})
    else
      send(pid, {:message, message})
    end

    :ok
  end

  defp input_family(%Aesir.Net.MoveRequest{}), do: "movement"
  defp input_family(%Aesir.Net.ActionRequest{}), do: "action"
  defp input_family(%Aesir.Net.SkillCast{}), do: "skill"
  defp input_family(%Aesir.Net.GroundSkillCast{}), do: "skill"
  defp input_family(_), do: "other"

  defp dispatch_input(message, state, attrs) do
    start = System.monotonic_time()
    result = PacketHandler.handle_message(message, state)
    Metrics.elapsed(:"aesir.input.handler", start, attrs)
    result
  end

  @impl true
  def init(%{handoff: meta, char_id: id, connection_pid: connection} = args) do
    :ok = SessionTimers.init()
    deadline = args[:deadline] || System.monotonic_time(:millisecond) + @import_ms
    {:ok, {:incoming, id, connection}, {:continue, {:import, meta, deadline}}}
  end

  def init(args) do
    :ok = SessionTimers.init()
    character = args[:character]
    game_state = PlayerState.new(character)

    case InventoryManager.load_character_inventory(character, game_state) do
      {:ok, updated_game_state} -> continue_init(args, character, updated_game_state)
      {:error, reason} -> {:stop, reason}
    end
  end

  defp continue_init(args, character, updated_game_state) do
    connection_pid = args[:connection_pid]
    account_id = updated_game_state.account_id

    combat_bans =
      if account_id do
        Auth.get_account!(account_id).group_id |> PortalAccess.combat_bans()
      else
        MapSet.new()
      end

    final_game_state =
      PlayerState.set_process_pid(%{updated_game_state | combat_bans: combat_bans}, self())

    # Monitor the connection process to detect crashes
    connection_monitor_ref = Process.monitor(connection_pid)

    state = %SessionState{
      game_state: final_game_state,
      connection_pid: connection_pid,
      connection_monitor_ref: connection_monitor_ref
    }

    register_player(final_game_state)

    with {:ok, entry} <- Directory.register(final_game_state),
         :ok <- bind_presence(args[:entry], final_game_state) do
      restore_player(character, monitor_directory(state, entry))
    else
      {:error, reason} ->
        UnitRegistry.unregister_player(final_game_state.character_id, self())
        {:stop, reason}
    end
  end

  defp restore_player(character, state) do
    {:ok, state} = HomunculusCommandHandler.restore(state, loaded_homunculus(character))

    # Restore the pet that was out at logout, held off the map until the
    # first map load spawns it.
    state = PetLifecycleHandler.restore(state, character)

    # Restore a mounted cart: load its rows, set the tier, and re-apply
    # SC_PUSHCART so the sprite folds into the spawn effect_state and the
    # walk-speed penalty is recomputed. Runs after registration so the
    # status apply can resolve the unit's entity info.
    state = CartHandler.load_on_spawn(character, state)

    # Restore a mounted Peco-Peco: re-apply SC_RIDING from the persisted
    # option bit so the sprite and speed/ASPD modifiers come back on spawn.
    state = MountHandler.load_on_spawn(character, state)

    # Restore an equipped Falcon: re-apply SC_FALCON from the persisted option
    # bit so the sprite folds into the spawn effect_state. A stale bit without
    # Falconry Mastery is cleared and persisted instead of being mirrored.
    state = FalconHandler.load_on_spawn(character, state)

    # Restore the statuses persisted at logout (rAthena sc_data), consuming
    # the saved rows. Runs after registration for the same reason as the cart.
    state = StatusPersistence.restore_on_spawn(state)
    state = SanctionHandler.restore_mute(state)
    state = StatusPersistence.restore_vitals(state, character)
    state = SkillCooldownPersistence.restore_on_spawn(state)
    {:noreply, state} = EquipProcHandler.reconcile_statuses(state)

    # Load the quest log (rAthena quest table). Non-consuming: the rows stay
    # the durable source of truth and are write-through updated on mutation.
    state = QuestPersistence.load_on_spawn(state)

    # Push an online presence snapshot to the party and send the initial roster
    # when the character is party'd. A missing party row or a live party that no
    # longer lists this character (kicked while offline) silently resets
    # `party_id` back to 0 (design "Login/logout").
    state = SocialHandler.restore_party(state)

    # The same for a character already in a guild at login; a no-op when the
    # player has no guild.
    state = SocialHandler.restore_guild(state)

    # Subscribe to mob despawns on this map so we can drop a combat target
    # when the mob we were attacking dies.
    # subscribe at spawn; re-subscribe on warp when warps land.
    Broadcast.subscribe_mob_despawns(state.game_state.map_name)

    # The player enters the map only when the client acks its first map load
    # (`MapLoadHandler`).
    {:ok, state}
  end

  @impl true
  def handle_continue(:handoff_export, state), do: Handoff.complete(state)

  def handle_continue({:import, meta, deadline}, {:incoming, id, connection} = incoming) do
    with {:ok, delta} <- Handoff.Time.measure(node(meta.from)),
         {:ok, %{session: %{game_state: %{character_id: ^id}}} = export} <-
           Handoff.request(meta, self()) do
      {:noreply, Handoff.import(Handoff.Time.rebase(export, delta), connection, deadline)}
    else
      _ -> {:stop, :handoff_failed, incoming}
    end
  catch
    kind, reason ->
      Logger.error(
        "Player #{id} import failed: #{Exception.format(kind, reason, __STACKTRACE__)}"
      )

      {:stop, :handoff_failed, incoming}
  end

  @impl true
  def handle_info(message, %Relay{} = relay), do: Relay.forward_info(message, relay)

  # Only the writer dispatches timer handles, including those still in flight.
  def handle_info({SessionTimers, _handle} = timer, state) do
    case SessionTimers.dispatch(timer) do
      {:deliver, message} -> handle_info(message, state)
      :stale -> {:noreply, state}
    end
  end

  def handle_info({:message, message, sent}, state) do
    received = System.monotonic_time()
    attrs = %{family: input_family(message)}

    Metrics.record(
      :"aesir.input.queue",
      (received - sent) / System.convert_time_unit(1, :second, :native),
      attrs
    )

    if state.parked_swing do
      Metrics.record(:"aesir.input.deferred", 1, attrs)

      CombatActionHandler.defer_input(state, fn resumed ->
        Metrics.elapsed(:"aesir.input.wait", received, attrs)
        dispatch_input(message, resumed, attrs)
      end)
    else
      dispatch_input(message, state, attrs)
    end
  end

  def handle_info({:combat, {:land_hits, at}}, %{parked_swing: parked} = state)
      when not is_nil(parked),
      do: CombatActionHandler.defer_landing(state, at)

  def handle_info({kind, event} = input, %{parked_swing: parked} = state)
      when not is_nil(parked) and
             (kind in [:message, :attack_intent, :taekwon_combo_timeout] or
                input == {:movement, :movement_completed} or
                {kind, elem(event, 0)} in [
                  {:movement, :delayed_walk},
                  {:combat, :auto_attack},
                  {:skill, :step_action}
                ]) do
    CombatActionHandler.defer_input(state, &handle_info(input, &1))
  end

  def handle_info({:combat, {:land_hits, at}}, state),
    do: state |> CombatActionHandler.land_hits(at) |> Handoff.after_combat()

  def handle_info({:combat, {:schedule_hit, landing}}, state),
    do: CombatActionHandler.handle_schedule_hit(landing, state)

  def handle_info({:fusion_loss, target_type}, state),
    do: HealthHandler.fusion_loss(target_type, state)

  def handle_info({:warmth_pass, id, time, targets}, state),
    do: {:noreply, WarmthHandler.pass(state, id, time, targets)}

  def handle_info({:warmth_settled, token, outcome}, state),
    do: {:noreply, WarmthHandler.settled(state, token, outcome)}

  def handle_info({:warmth_observe, payload, target}, state),
    do: {:noreply, WarmthHandler.observe(state, payload, target)}

  def handle_info({:DOWN, ref, :process, _, _}, %{warmth: %{monitor: ref, token: token}} = state),
    do: {:noreply, WarmthHandler.settled(state, token, :gone)}

  def handle_info({:combat, {:swing_resume, token}}, state),
    do: state |> CombatActionHandler.resume_swing(token) |> Handoff.after_combat()

  def handle_info(
        {:DOWN, ref, :process, _pid, _reason},
        %{parked_swing: %{monitor: ref, token: token}} = state
      ),
      do: state |> CombatActionHandler.resume_swing(token) |> Handoff.after_combat()

  # Player-state facts (PlayerEvents) that can flip a questinfo condition. The
  # emitters (inventory/shop/experience/progression/script handlers) announce
  # what they did without naming QuestInfo; the session reacts by re-evaluating
  # this player's quest-icon bubbles. An inventory change is published too, since
  # a purchase, a sale or a pickup only changes the session's own state.
  @impl true
  def handle_info(:inventory_changed, state) do
    {:noreply, state} =
      state
      |> StateCommit.commit(state.game_state)
      |> EquipProcHandler.reconcile_inventory_change()

    QuestInfoView.request_refresh()
    {:noreply, state}
  end

  @impl true
  def handle_info(:progression_changed, state) do
    SkillLearningHandler.refresh_skill_list(state)
    QuestInfoView.request_refresh()
    {:noreply, state}
  end

  @impl true
  def handle_info(event, state)
      when event in [:quest_changed, :vars_changed] do
    QuestInfoView.request_refresh()
    {:noreply, state}
  end

  @impl true
  def handle_info(:refresh_quest_info, state) do
    QuestInfoView.coalesce()
    {:noreply, QuestInfoView.refresh(state)}
  end

  @impl true
  def handle_info({:sanction_tick, status, generation, due}, state)
      when status in [:sc_jailed, :sc_nochat] do
    {:noreply, SanctionHandler.tick(state, status, generation, due)}
  end

  def handle_info(:natural_heal_tick, state) do
    SessionTimers.send_after(:natural_heal_tick, @natural_heal_interval)
    NaturalHealHandler.handle_tick(state, @natural_heal_interval)
  end

  @impl true
  def handle_info(:rental_expiry_tick, state) do
    SessionTimers.send_after(:rental_expiry_tick, @rental_expiry_interval)
    {:noreply, RentalExpiry.sweep(state, NaiveDateTime.utc_now())}
  end

  # Movement: the self-armed walk tick, and the cross-domain movement_completed
  # orchestrator that routes arrival to whichever domain the player's action
  # state and movement intent say it serves (combat, skill, pickup, or a plain
  # walk) - kept here rather than in a handler since the routing itself spans
  # domains.
  @impl true
  def handle_info({:timeout, timer, {:movement, :movement_tick}}, state) do
    with {due, _, ^timer} <- state.game_state.pending_step, true <- Metrics.enabled?() do
      Metrics.timer("movement", due)
    end

    MovementHandler.handle_step(timer, state)
  end

  def handle_info({:movement, {:delayed_walk, x, y}}, state) do
    MovementHandler.handle_delayed_walk(state, x, y)
  end

  def handle_info({:movement, {:delayed_walk, x, y, opts, action}}, state) do
    MovementHandler.handle_delayed_walk(state, x, y, opts, action)
  end

  def handle_info({:movement, :resume_run}, state) do
    MovementHandler.handle_resume_run(state)
  end

  def handle_info({:movement, :cast_walk_stopped}, state) do
    MovementHandler.handle_cast_walk_stopped(state)
  end

  def handle_info({:movement, :movement_completed}, %{game_state: game_state} = state) do
    # Save position to database asynchronously
    {map, x, y} = PlayerState.saved_point(game_state, Handoff.flag_reader(state))
    CharacterPersistence.update_position(game_state.character_id, x, y, map, async: true)

    # Orchestrate based on action state and movement intent
    case {game_state.action_state, game_state.movement_intent} do
      {:combat_moving, :combat} when game_state.combat_target_id != nil ->
        # Combat movement completed, attempt attack
        CombatActionHandler.handle_reached_attack_position(state)

      {:skill_moving, :skill} ->
        # Reached casting range, dispatch the pending skill
        SkillHandler.handle_reached_skill_position(state)

      {:moving_to_item, :pickup} when game_state.pickup_target_id != nil ->
        # Reached the ground item, attempt pickup
        PickupHandler.handle_reached_item(state)

      {:moving, _} ->
        # Normal movement completed, transition to idle
        case PlayerState.transition_to(game_state, :idle) do
          {:ok, transitioned_state} ->
            {:noreply, StateCommit.commit(state, transitioned_state)}

          _ ->
            {:noreply, state}
        end

      other ->
        # Already in appropriate state or unexpected state
        Logger.debug("Movement completed but in unexpected state: #{inspect(other)}")
        {:noreply, state}
    end
  end

  @impl true
  def handle_info({:navigation, {:materialized, ref, index, result}}, state) do
    NavigationHandler.handle_materialized(state, ref, index, result)
  end

  @impl true
  def handle_info({:navigation, {:routed, ref, result}}, state) do
    NavigationHandler.handle_routed(state, ref, result)
  end

  def handle_info({:message, message}, state) do
    PacketHandler.handle_message(message, state)
  end

  @impl true
  def handle_info({:timeout, ref, {:homunculus, event}}, state) do
    HomunculusCommandHandler.info(event, ref, state)
  end

  def handle_info({:timeout, ref, {:pet, event}}, state) do
    PetCommandHandler.info(event, ref, state)
  end

  # Combat: cross-unit heal sent to this player, and the
  # self-armed auto-attack loop tick.
  @impl true
  def handle_info({:combat, {:apply_heal, amount, source_id}}, state) do
    HealthHandler.apply_heal(amount, source_id, state)
  end

  @impl true
  def handle_info({:combat, {:restore_sp, amount}}, state) do
    HealthHandler.apply_script_vitals({:heal, 0, amount}, state)
  end

  @impl true
  def handle_info({:combat, {:pvp_kill_credit, _killer_id}}, state) do
    CombatActionHandler.handle_pvp_kill_credit(state)
  end

  @impl true
  def handle_info({:combat, :start_pvp_score}, state), do: {:noreply, PvpScore.start(state)}

  @impl true
  def handle_info({:combat, :forced_respawn}, state), do: HealthHandler.forced_respawn(state)

  @impl true
  def handle_info({:combat, {:auto_attack, target_id}}, state) do
    CombatActionHandler.handle_auto_attack(state, target_id)
  end

  @impl true
  def handle_info({:attack_intent, {_target_type, target_id}}, state) do
    CombatActionHandler.handle_attack_request(state, target_id, 0)
  end

  # Combat: the combo-window timeout that expires an unconsumed Monk combo.
  @impl true
  def handle_info({:combo_timeout, generation}, state) do
    CombatActionHandler.handle_combo_timeout(state, generation)
  end

  def handle_info({:taekwon_combo_timeout, generation}, state) do
    CombatActionHandler.handle_taekwon_combo_timeout(state, generation)
  end

  # Skill: the cast-timer resolution, and the generic deferred-effect seam
  # (`Skill.defer/3`) that runs `module.deferred/2` on the caster's own state.
  @impl true
  def handle_info({:skill, {:cast_complete, token}}, state) do
    SkillHandler.handle_cast_complete(state, token)
  end

  @impl true
  def handle_info({:skill, {:step_action, timer}}, state) do
    SkillHandler.handle_step_action(state, timer)
  end

  @impl true
  def handle_info({:skill, {:deferred, module, payload}}, state) do
    if function_exported?(module, :deferred, 2) do
      SkillHandler.handle_deferred(state, module, payload)
    else
      Logger.error(
        "PlayerSession dropped deferred skill effect: #{inspect(module)} does not implement deferred/2"
      )

      {:noreply, state}
    end
  end

  # A skill attack made for this player from another process
  # (`Origin.report_skill_attack/2`).
  @impl true
  def handle_info({:skill, {:attacked, generations}}, state) do
    SkillHandler.handle_attacked(state, generations)
  end

  # Progression: job change and stat/skill resets (ProgressionHandler), plus
  # each contributing attacker's final damage-based EXP grant for a mob kill
  # (already scaled by the damage/bonus/penalty math; only the killed mob's
  # race and class are still ours to apply, through this session's equipment
  # EXP bonuses).
  @impl true
  def handle_info({:progression, {:mob_kill_exp, base, job, mob_race, mob_class}}, state) do
    ExperienceHandler.handle_gain_exp(base, job, mob_race, mob_class, state)
  end

  @impl true
  def handle_info({:progression, msg}, state) do
    ProgressionHandler.info(msg, state)
  end

  # Stats: `{:stats, :recalculate}` is the plain cached-stats recompute;
  # `{:stats, :status_changed}` (status interpreter and tick manager) runs the
  # richer reconciliation that settles status-driven side effects (Fury /
  # Mental Strength and friends).
  @impl true
  def handle_info({:stats, :recalculate}, state) do
    StatsManager.handle_recalculate_stats(state)
  end

  @impl true
  def handle_info({:stats, {:status_changed, status_id, event}}, state) do
    {:noreply, StatusManager.refresh_status(state, status_id, event)}
  end

  @impl true
  def handle_info({:stats, :status_changed}, state) do
    {:noreply, StatusManager.recalculate_after_status_change(state)}
  end

  # Loot: drop rolling and hunting-quest kill credit.
  @impl true
  def handle_info({:loot, msg}, state) do
    LootHandler.info(msg, state)
  end

  # Social: party/guild presence lifecycle.
  @impl true
  def handle_info({:social, msg}, state) do
    SocialHandler.info(msg, state)
  end

  @impl true
  def handle_info({:mob_despawned, mob_instance_id}, state) do
    CombatActionHandler.handle_mob_despawned(mob_instance_id, state)
  end

  @impl true
  def handle_info(:connection_closed, %{game_state: game_state} = state) do
    Logger.info("Player #{game_state.character_id} connection closed")
    {:stop, :normal, state}
  end

  @impl true
  def handle_info({:equip_autobonus_expire, key, generation}, state) do
    EquipProcHandler.expire(state, key, generation)
  end

  @impl true
  def handle_info({:invincibility, event}, state) do
    Invincibility.handle_info(event, state)
  end

  @impl true
  def handle_info({:spirit_sphere_expire, generation}, state) do
    SpiritSphereHandler.expire(state, generation)
  end

  @impl true
  def handle_info({:deferred_skill_timeout, token}, state) do
    SkillHandler.handle_deferred_timeout(state, token)
  end

  @impl true
  def handle_info({:skill_text_input_timeout, request_id}, state) do
    SkillTextInputHandler.handle_timeout(state, request_id)
  end

  @impl true
  def handle_info({:trade, event}, state) do
    TradeHandler.handle_trade_event(state, event)
  end

  @impl true
  def handle_info({:trade_invite_expired, requester_char_id, token}, state) do
    TradeHandler.handle_invite_expiry(requester_char_id, token, state)
  end

  @impl true
  def handle_info({:trade_invite_cancelled, reason}, state) do
    TradeHandler.handle_invite_cancelled(reason, state)
  end

  @impl true
  def handle_info(
        {:DOWN, ref, :process, pid, _reason},
        %{trade: %{monitor: ref, pid: pid}} = state
      ) do
    TradeHandler.handle_trade_down(ref, pid, state)
  end

  # The invited seller session ended before settling the in-flight checkout.
  @impl true
  def handle_info(
        {:DOWN, ref, :process, _pid, _reason},
        %{vending_purchase: %{monitor: ref}} = state
      ) do
    VendingHandler.handle_seller_down(state)
  end

  # The active NPC interaction ended (close / idle-timeout / crash). The dialog
  # it took over, if any, holds the player again; otherwise the lock clears,
  # freeing the player to talk to NPCs again, and an NPC event queued while the
  # dialog was open is released. The session always survives (this monitor
  # never propagates the interaction's exit). Matched ahead of the connection
  # :DOWN below so a finished dialog isn't mistaken for a dropped connection.
  @impl true
  def handle_info(
        {:DOWN, ref, :process, _pid, _reason},
        %{interaction_lock: {_lock_pid, ref, _gid}} = state
      ) do
    {:noreply, NpcInteractionHandler.script_ended(state)}
  end

  def handle_info({:initial_snapshot, connection, ref}, state) when is_pid(connection) do
    if state.connection_pid == connection, do: send(connection, {:initial_snapshot, :finish, ref})
    {:noreply, state}
  end

  # A frame of a script running in its own process, already routed, or one of
  # this session's own while its client is on the way to another node.
  @impl true
  def handle_info({:send, _channel, _payload} = frame, state),
    do: {:noreply, Handoff.send_frame(state, frame)}

  # A queued NPC event's dequeue delay elapsed.
  @impl true
  def handle_info({:npc, {:run_queued_event, gid, label, npc_pid}}, state) do
    {:noreply, NpcEventQueue.run_queued(state, gid, label, npc_pid)}
  end

  @impl true
  def handle_info({:npc, :close_dialog}, state),
    do: {:noreply, NpcInteractionHandler.close_dialog(state)}

  @impl true
  def handle_info({:npc_timer_fire, ref}, state), do: {:noreply, NpcTimerHandler.fire(state, ref)}

  def handle_info(
        {:DOWN, ref, :process, entry, reason},
        %{directory_entry: entry, directory_monitor_ref: ref} = state
      ) do
    recover_directory(state, reason)
  end

  # A connection dropped within 10 s of a combat action leaves the character in
  # the world for 10 s, owning its online presence, so the account cannot log in
  # again meanwhile. The decision is taken once, here.
  @impl true
  def handle_info(
        {:DOWN, ref, :process, _pid, _reason},
        %{connection_monitor_ref: ref, game_state: game_state} = state
      ) do
    Logger.info("Player #{game_state.character_id} connection process died")

    if Logout.within_window?(Map.get(state, :canlog_at), System.monotonic_time(:millisecond)) and
         bind_presence(:linger, game_state) == :ok do
      timer = SessionTimers.start_timer(@linger_ms, {:logout, :linger_expired})
      {:noreply, Map.put(state, :lingering, timer)}
    else
      stop_after_swing(state)
    end
  end

  # Unmatched monitors can belong to a previous directory entry or connection.
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    with :error <- NpcInteractionHandler.backup_ended(ref, state),
         :error <- NpcTimerHandler.npc_down(state, ref) do
      {:noreply, state}
    else
      {:ok, state} -> {:noreply, state}
    end
  end

  def handle_info({:timeout, timer, {:logout, :linger_expired}}, %{lingering: timer} = state),
    do: stop_after_swing(state)

  def handle_info({:timeout, _stale, {:logout, :linger_expired}}, state), do: {:noreply, state}

  # Another connection logged the character in: this session saves and ends even while it lingers.
  def handle_info({:logout, :taken_over}, %{game_state: game_state} = state) do
    Logger.info("Player #{game_state.character_id} logged out for a new login")
    state |> Handoff.abandon(:taken_over) |> stop_after_swing()
  end

  def handle_info(
        {:handoff, {:deadline, token}},
        %{handoff: %Handoff{ticket: %{token: token}}, game_state: game_state} = state
      ) do
    Logger.info("Player #{game_state.character_id} did not reach the other node in time")
    state |> Handoff.abandon(:deadline) |> stop_after_swing()
  end

  def handle_info({:handoff, {:deadline, _stale}}, state), do: {:noreply, state}

  # Heard here only while the client is on the way to another node: a connection
  # takes its account's kicks itself.
  def handle_info({:player_event, %{event: "kick_connection", reason: reason}}, state) do
    Logger.info("Player #{state.game_state.character_id} kicked on its way: #{reason}")
    state |> Handoff.abandon(:kicked) |> stop_after_swing()
  end

  def handle_info({:logout, :parked_expired}, %{parked_swing: parked} = state)
      when not is_nil(parked),
      do: {:stop, :normal, state}

  # Unknown messages must not crash a live player session.
  def handle_info(message, %{game_state: game_state} = state) do
    Logger.error(
      "PlayerSession #{game_state.character_id} received unknown info: #{inspect(message)}"
    )

    {:noreply, state}
  end

  @impl true
  def handle_cast(message, %Relay{} = relay), do: Relay.forward_cast(message, relay)

  def handle_cast({:skill, request} = input, %{parked_swing: parked} = state)
      when not is_nil(parked) and elem(request, 0) in [:auto_cast, :proc_cast, :equip_proc] do
    CombatActionHandler.defer_input(state, &handle_cast(input, &1))
  end

  @impl true
  def handle_cast(
        {:homunculus, {:knockback, gid, expected_x, expected_y, map_name, x, y}},
        state
      ) do
    {:noreply,
     HomunculusMovementHandler.knockback(
       state,
       gid,
       expected_x,
       expected_y,
       map_name,
       x,
       y
     )}
  end

  def handle_cast({:homunculus, {:force_stop, gid}}, state) do
    {:noreply, HomunculusMovementHandler.force_stop(state, gid)}
  end

  def handle_cast({:homunculus, {:turn, gid, dir}}, state) do
    {:noreply, HomunculusMovementHandler.turn(state, gid, dir)}
  end

  def handle_cast({:homunculus, command}, state) do
    HomunculusCommandHandler.cast(command, state)
  end

  def handle_cast({:pet, command}, state) do
    PetCommandHandler.cast(command, state)
  end

  @impl true
  def handle_cast({:navigation, {:start, target, opts}}, state) do
    NavigationHandler.start(state, target, opts)
  end

  # Visibility: another player's session directly casting to this one as it
  # enters or leaves view range (point-to-point, not PubSub - MovementHandler
  # resolves the target session and casts to it directly).
  @impl true
  def handle_cast({:visibility, {:player_entered_view, other_char_id}}, state) do
    VisibilityHandler.entered_view(other_char_id, state)
  end

  @impl true
  def handle_cast({:visibility, {:player_left_view, other_char_id, _other_account_id}}, state) do
    VisibilityHandler.left_view(other_char_id, state)
  end

  @impl true
  def handle_cast({:visibility, {:homunculus_entered_view, gid}}, state) do
    VisibilityHandler.homunculus_entered_view(gid, state)
  end

  @impl true
  def handle_cast({:visibility, {:homunculus_left_view, gid}}, state) do
    VisibilityHandler.homunculus_left_view(gid, state)
  end

  @impl true
  def handle_cast({:visibility, {:homunculus_died, gid}}, state) do
    VisibilityHandler.homunculus_died(gid, state)
  end

  @impl true
  def handle_cast({:visibility, {:homunculus_vanished, gid, reason}}, state) do
    VisibilityHandler.homunculus_vanished(gid, reason, state)
  end

  @impl true
  def handle_cast({:visibility, {:pet_entered_view, gid}}, state) do
    VisibilityHandler.pet_entered_view(gid, state)
  end

  @impl true
  def handle_cast({:visibility, {:pet_left_view, gid}}, state) do
    VisibilityHandler.pet_left_view(gid, state)
  end

  @impl true
  def handle_cast({:visibility, {:pet_vanished, gid, reason}}, state) do
    VisibilityHandler.pet_vanished(gid, reason, state)
  end

  # Movement: the knockback landing delegates to MovementHandler (stop +
  # position-set, same shape as the mob path). The walk-delay cast (post-hit
  # slow) applies its bookkeeping here then delegates its stop to the same
  # force-stop path as the forced-stop cast (skill/stun interrupts) -
  # deliberately not the knockback stop, since a player's stop is conditional
  # and sends a client-visible MoveStop packet. The warp cast (on-touch warp
  # NPCs, AL_WARP, GM @warp) delegates too.
  @impl true
  def handle_cast({:movement, {:knockback, expected_x, expected_y, map_name, x, y}}, state) do
    MovementHandler.handle_knockback(expected_x, expected_y, map_name, x, y, state)
  end

  def handle_cast({:movement, {:blow, stamp, from, distance, opts}}, state) do
    MovementHandler.handle_blow(stamp, from, distance, opts, state)
  end

  def handle_cast({:movement, {:turn, stamp, dir}}, state) do
    MovementHandler.handle_turn(stamp, dir, state)
  end

  def handle_cast({:movement, {:displace, expected_x, expected_y, map_name, x, y}}, state) do
    MovementHandler.handle_displacement(state, expected_x, expected_y, map_name, x, y)
  end

  def handle_cast({:movement, {:movepos, expected_x, expected_y, map_name, x, y}}, state) do
    MovementHandler.handle_movepos(state, expected_x, expected_y, map_name, x, y)
  end

  @impl true
  def handle_cast({:movement, {:recheck_touch, position}}, state) do
    MovementHandler.recheck_touch(state, position)
  end

  def handle_cast({:movement, {:recheck_touch, position, gid}}, state) do
    MovementHandler.recheck_touch(state, position, gid)
  end

  @impl true
  def handle_cast({:npc, {:relocated, char_id, target, audience}}, state) do
    {:noreply, MovementHandler.refresh_placement(state, char_id, target, audience)}
  end

  def handle_cast({:npc, {:touch_handoff, gid, excluded}}, state) do
    {:noreply, TouchHandler.handle_handoff(state, gid, excluded)}
  end

  @impl true
  def handle_cast({:npc, {:queue_event, gid, label, npc_pid}}, state) do
    {:noreply, NpcEventQueue.dispatch(state, gid, label, nil, npc_pid)}
  end

  @impl true
  def handle_cast({:movement, :force_stop}, state) do
    MovementHandler.handle_force_stop(state)
  end

  def handle_cast({:movement, :run}, state) do
    MovementHandler.handle_run(state)
  end

  def handle_cast({:movement, {:run_ended, generation}}, state) do
    MovementHandler.handle_run_ended(state, generation)
  end

  @impl true
  def handle_cast({:movement, {:walk_delay, duration}}, state) do
    MovementHandler.handle_walk_delay(state, duration)
  end

  @impl true
  def handle_cast({:movement, warp} = request, state)
      when redirected?(state) and elem(warp, 0) in [:warp, :warp_with_fee, :castle_ejection],
      do: {:noreply, Handoff.defer_warp(state, request)}

  @impl true
  def handle_cast({:movement, {:warp, map_name, x, y}}, state) do
    WarpHandler.handle_warp(map_name, x, y, state)
  end

  @impl true
  def handle_cast(
        {:movement, {:castle_ejection, castle_id, source_map, capture_epoch}},
        state
      ) do
    WarpHandler.handle_castle_ejection(castle_id, source_map, capture_epoch, state)
  end

  @impl true
  def handle_cast({:movement, {:warp_with_fee, map_name, x, y, zeny}}, state) do
    WarpHandler.handle_warp_with_fee(map_name, x, y, zeny, state)
  end

  @impl true
  def handle_cast({:waiting_room, {:kick, room_gid}}, state) do
    WaitingRoomHandler.handle_kick(state, room_gid)
  end

  # Inventory: item grants (GM @item, NPC/quest rewards), a soul link's fragment
  # and the break/repair pair (natural weapon break on a swing, GM @repairall).
  @impl true
  def handle_cast({:inventory, {:give_item, item_def, amount}}, state) do
    InventoryManager.handle_give_item_cast(item_def, amount, state)
  end

  @impl true
  def handle_cast({:inventory, {:give_item, item_def, amount, opts}}, state) do
    InventoryManager.handle_give_item_cast(item_def, amount, state, opts)
  end

  @impl true
  def handle_cast({:inventory, {:consume_link_fragment, generation}}, state) do
    InventoryManager.consume_link_fragment(generation, state)
  end

  @impl true
  def handle_cast({:inventory, {:break_equip, slot}}, state) do
    InventoryManager.handle_break_equip(slot, state)
  end

  @impl true
  def handle_cast({:equipment, {:autobonus_activate, key, source_identity}}, state) do
    EquipProcHandler.activate(state, key, source_identity)
  end

  @impl true
  def handle_cast({:inventory, :repair_all}, state) do
    InventoryManager.handle_repair_all(state)
  end

  @impl true
  def handle_cast({:combat, :stop_attack}, state) do
    CombatActionHandler.handle_stop_attack(state)
  end

  @impl true
  def handle_cast({:combat, {:cicada_block, block}}, state) do
    HealthHandler.handle_cicada_block(block, state)
  end

  def handle_cast({:combat, :parry}, state) do
    CombatActionHandler.handle_parry(state)
  end

  def handle_cast({:combat, {:tumble_block, attacker, at}}, state) do
    HealthHandler.handle_tumble_block(attacker, at, state)
  end

  @impl true
  def handle_cast({:equipment, {:strip, slots, opts}}, state) do
    EquipmentHandler.handle_strip(slots, opts, state)
  end

  @impl true
  def handle_cast({:equipment, {:unequip_slot, slot}}, state) do
    EquipmentHandler.handle_unequip_slot(slot, state)
  end

  # Skill: a deleted ground group settles the ammunition it deferred.
  @impl true
  def handle_cast({:skill, {:settle_deferred_ammo, qty}}, state) do
    SkillHandler.handle_settle_deferred_ammo(qty, state)
  end

  # Skill: another unit cancels this player's cast (Mind Breaker, Spell Breaker).
  @impl true
  def handle_cast({:skill, :interrupt}, state) do
    SkillHandler.interrupt_cast(state)
  end

  # Skill: another unit cancels this player's cast unless it is protected (Provoke).
  @impl true
  def handle_cast({:skill, :interrupt_cancelable}, state) do
    {:noreply, SkillHandler.interrupt_cast_on_damage(state)}
  end

  # Skill: a bolt SA_AUTOSPELL armed, procced by one of this player's weapon
  # hits. Cast to self() by the combat path from inside this very session, so
  # it runs after the triggering hit has fully committed, on state this
  # session already wrote.
  @impl true
  def handle_cast({:skill, {:auto_cast, skill_id, level, target}}, state) do
    SkillHandler.handle_auto_cast(state, skill_id, level, target)
  end

  # Skill: an already resolved proc cast from this player's own equipment.
  @impl true
  def handle_cast({:skill, {:proc_cast, skill_id, level, target}}, state) do
    SkillHandler.handle_proc_cast(state, skill_id, level, target)
  end

  # Skill: an equipment proc selected for this player by a hit they dealt or
  # took, or a skill they used. Its usability check and rolls run here, on the
  # wearer's own state.
  @impl true
  def handle_cast({:skill, {:equip_proc, candidate}}, state) do
    SkillHandler.handle_equip_proc(state, candidate)
  end

  # Unit: vitals casts (damage, SP drain/restore), all handled in
  # HealthHandler. Heal stays under `:combat` - the player heal carries
  # received-heal-rate scaling that is genuinely player-only.
  @impl true
  def handle_cast({:unit, {:apply_damage, damage, attacker_id, metadata}}, state) do
    HealthHandler.apply_damage(damage, attacker_id, metadata, state)
  end

  def handle_cast({:unit, {:apply_damage, damage, attacker_id}}, state) do
    HealthHandler.apply_damage(damage, attacker_id, state)
  end

  @impl true
  def handle_cast({:unit, {:apply_vanish, hp_percent, sp_percent, source}}, state) do
    HealthHandler.apply_vanish(hp_percent, sp_percent, source, state)
  end

  @impl true
  def handle_cast({:unit, {:apply_passive_hp_loss, amount}}, state) do
    HealthHandler.apply_passive_hp_loss(amount, state)
  end

  @impl true
  def handle_cast({:unit, {:apply_coma, source, metadata}}, state) do
    HealthHandler.apply_coma(source, metadata, state)
  end

  @impl true
  def handle_cast({:unit, {:record_skill_hit, skill_id, skill_level}}, state) do
    HealthHandler.record_skill_hit(skill_id, skill_level, state)
  end

  @impl true
  def handle_cast({:unit, {:drain_sp, amount}}, state) do
    HealthHandler.consume_sp(amount, state)
  end

  @impl true
  def handle_cast({:unit, {:energy_coat_debit, generation, amount}}, state) do
    HealthHandler.debit_energy_coat(generation, amount, state)
  end

  @impl true
  def handle_cast({:unit, {:status_upkeep, status_id, generation, cost}}, state) do
    HealthHandler.pay_status_upkeep(status_id, generation, cost, state)
  end

  @impl true
  def handle_cast({:unit, {:kaahi, generation, reserved}}, state) do
    HealthHandler.settle_kaahi(generation, reserved, state)
  end

  @impl true
  def handle_cast({:unit, {:zap_hp, amount}}, state) do
    HealthHandler.zap_hp(amount, state)
  end

  @impl true
  def handle_cast({:unit, {:restore_sp, amount}}, state) do
    HealthHandler.restore_sp(amount, state)
  end

  @impl true
  def handle_cast({:unit, {:percent_restore, hp_rate, sp_rate, source_id}}, state) do
    HealthHandler.percent_restore(hp_rate, sp_rate, source_id, state)
  end

  @impl true
  def handle_cast({:unit, {:set_vitals, opts}}, state) do
    HealthHandler.set_vitals(opts, state)
  end

  @impl true
  def handle_cast({:action, :sit}, state) do
    SitHandler.handle_sit(state)
  end

  @impl true
  def handle_cast({:action, :stand_on_damage}, state) do
    {:noreply, SitHandler.stand_and_settle(state)}
  end

  @impl true
  def handle_cast({:action, :force_stand}, state) do
    SitHandler.handle_force_stand(state)
  end

  @impl true
  def handle_cast({:action, {:taekwon_rest, change}}, state) do
    SitHandler.handle_rest(change, state)
  end

  @impl true
  def handle_cast({:progression, :clear_death_count}, state) do
    ProgressionHandler.handle_clear_death_count(state)
  end

  # Progression: GM base/job level grants (`@baselevelup`/`@joblevelup`).
  @impl true
  def handle_cast({:progression, {:add_base_level, amount}}, state) do
    ProgressionHandler.handle_add_base_level(amount, state)
  end

  @impl true
  def handle_cast({:progression, {:add_job_level, amount}}, state) do
    ProgressionHandler.handle_add_job_level(amount, state)
  end

  # Mount: GM `@mount` toggle, bypassing the KN_RIDING learned gate.
  @impl true
  def handle_cast({:mount, :gm_toggle}, state) do
    MountHandler.gm_toggle(state)
  end

  @impl true
  def handle_cast({:skill, :toggle_show_delay}, state) do
    {:noreply, SkillHandler.toggle_show_delay(state)}
  end

  @impl true
  def handle_cast({:skill, :toggle_attack_immune}, state) do
    {:noreply, SkillHandler.toggle_attack_immune(state)}
  end

  # Skill: the spirit-sphere write path (Monk). Summon/consume timed spheres
  # route to SpiritSphereHandler, the single-writer handler for that state.
  @impl true
  def handle_cast({:skill, {:summon_spirit_sphere, duration, cap}}, state) do
    SpiritSphereHandler.summon(state, duration, cap)
  end

  @impl true
  def handle_cast({:skill, {:remember_song, skill_id, level}}, state) do
    SkillHandler.remember_song(state, skill_id, level)
  end

  # Skill: the spirit-exchange write path (Monk). Receive/absorb spirit spheres
  # and the deferred absorb result route to their handlers.
  @impl true
  def handle_cast({:skill, {:receive_spirit_sphere, request}}, state) do
    SpiritExchangeHandler.receive_sphere(state, request)
  end

  @impl true
  def handle_cast({:skill, {:absorb_spirit_spheres, request}}, state) do
    SpiritExchangeHandler.absorb_spheres(state, request)
  end

  @impl true
  def handle_cast({:skill, {:spirit_absorb_result, token, target_id, count}}, state) do
    SkillHandler.handle_spirit_absorb_result(state, token, target_id, count)
  end

  @impl true
  def handle_cast({:vending, {:purchase_invite, buyer_pid, request_id}}, state) do
    VendingHandler.handle_purchase_invite(state, buyer_pid, request_id)
  end

  @impl true
  def handle_cast({:npc, {:credit_zeny, amount}}, state) do
    ScriptEffectHandler.handle_gm_credit_zeny(amount, state)
  end

  # NPC: owner-event dispatch; script_apply is a call (see handle_call clauses).
  @impl true
  def handle_cast({:npc, {:script_apply, op, on_result}}, state) do
    {:reply, result, state} = ScriptEffectHandler.handle_script_apply(op, state)
    on_result.(result)
    {:noreply, state}
  end

  @impl true
  def handle_cast({:npc, {:run_attached_event, module, gid, label, npc_pid}}, state) do
    {:noreply, NpcOwnerEventHandler.run(module, gid, label, npc_pid, state)}
  end

  @impl true
  def handle_cast({:npc, {:timer_start, gid, from_ms, npc_pid}}, state) do
    {:noreply, NpcTimerHandler.start(state, gid, from_ms, npc_pid)}
  end

  @impl true
  def handle_cast({:npc, :timer_stop}, state), do: {:noreply, NpcTimerHandler.stop(state)}

  def handle_cast({:npc, {:script_paused, interaction_pid}}, state),
    do: {:noreply, NpcInteractionHandler.script_paused(interaction_pid, state)}

  # A Coordinator-broadcast ground-item vanish: forward it like any other packet
  # but also drop the id from `visible_items` so re-entering the cell's range
  # later re-spawns the item via the walk-up diff.
  @impl true
  def handle_cast({:send_packet, %ItemVanished{} = packet}, state) do
    VisibilityHandler.item_vanished(packet, state)
  end

  @impl true
  def handle_cast({:send_packet, %SkillUnitDespawn{} = packet}, state) do
    VisibilityHandler.skill_unit_despawned(packet, state)
  end

  @impl true
  def handle_cast(
        {:send_packet, packet},
        %{game_state: game_state, connection_pid: connection_pid} = state
      ) do
    if connection_pid do
      MessageRouter.send_to(connection_pid, packet)
    else
      raise "No connection PID for player #{game_state.character_id}"
    end

    {:noreply, state}
  end

  # Stats: client status-sync casts and the async recalculate variant (the
  # sync call variant lives in the handle_call block below).
  @impl true
  def handle_cast({:stats, {:send_status_update, param_id, value}}, state) do
    StatsManager.handle_send_status_update(param_id, value, state)
  end

  @impl true
  def handle_cast({:stats, {:send_status_updates, status_map}}, state) do
    StatsManager.handle_send_status_updates(status_map, state)
  end

  @impl true
  def handle_cast({:stats, :recalculate}, state) do
    StatsManager.handle_recalculate_stats(state)
  end

  # Unknown messages must not crash a live player session.
  def handle_cast(message, %{game_state: game_state} = state) do
    Logger.error(
      "PlayerSession #{game_state.character_id} received unknown cast: #{inspect(message)}"
    )

    {:noreply, state}
  end

  # get_state stays bare: a ubiquitous utility call, not a domain message.
  defp loaded_homunculus(%{homunculus: %Ecto.Association.NotLoaded{}}), do: nil
  defp loaded_homunculus(%{homunculus: homunculus}), do: homunculus

  @impl true
  def handle_call(request, from, %Relay{} = relay), do: Relay.forward_call(request, from, relay)

  def handle_call(:await_import, _from, %{game_state: player} = state),
    do: {:reply, {:ok, {player.map_name, player.x, player.y}}, state}

  def handle_call({:handoff_export, target}, from, state), do: Handoff.pull(target, from, state)

  def handle_call({:gm_sanction, target, issuer, action}, _from, state),
    do: SanctionHandler.handle_command(target, issuer, action, state)

  def handle_call({:gm_move, kind, entry, group, destination}, _from, state),
    do: GmMovement.handle_move(kind, entry, group, destination, state)

  def handle_call({:raise_on_map, map, token}, _from, state),
    do: HealthHandler.raise_on_map(map, token, state)

  def handle_call(:get_state, _from, state) do
    {:reply, state, state}
  end

  @impl true
  def handle_call({:homunculus, command}, from, state) do
    HomunculusCommandHandler.call(command, from, state)
  end

  def handle_call({:pet, command}, from, state) do
    PetCommandHandler.call(command, from, state)
  end

  # Inventory: synchronous single-row mutations.
  @impl true
  def handle_call({:inventory, {:repair_item, index}}, _from, state) do
    InventoryManager.handle_repair_item(index, state)
  end

  # Unit: vitals calls (SP debit, resurrect).
  @impl true
  def handle_call({:unit, {:try_consume_sp, amount}}, _from, state) do
    HealthHandler.try_consume_sp(amount, state)
  end

  @impl true
  def handle_call({:unit, {:try_consume_vitals, opts}}, _from, state) do
    HealthHandler.try_consume_vitals(opts, state)
  end

  @impl true
  def handle_call({:unit, {:resurrect, source_id, hp_percent}}, _from, state) do
    HealthHandler.handle_resurrect(source_id, hp_percent, state)
  end

  # Stats: the synchronous stat calls (the async cast variants live in the
  # handle_cast block above).
  @impl true
  def handle_call({:stats, {:update_base_stat, stat_name, new_value}}, _from, state) do
    StatsManager.handle_update_base_stat(stat_name, new_value, state)
  end

  @impl true
  def handle_call({:stats, :recalculate}, _from, state) do
    StatsManager.handle_sync_recalculate_stats(state)
  end

  @impl true
  def handle_call({:stats, :get_current_stats}, _from, state) do
    StatsManager.handle_get_current_stats(state)
  end

  # Status: apply/remove/query status effects.
  @impl true
  def handle_call({:status, {:apply_status, status_id, status_params}}, _from, state) do
    StatusManager.handle_apply_status(status_id, status_params, state)
  end

  @impl true
  def handle_call({:status, {:remove_status, status_id}}, _from, state) do
    StatusManager.handle_remove_status(status_id, state)
  end

  @impl true
  def handle_call({:status, {:has_status, status_id}}, _from, state) do
    StatusManager.handle_has_status(status_id, state)
  end

  # Vending checkout seam. The lower-id participant parks in a call on the
  # higher-id one, which settles the atomic transaction and replies with the
  # caller's part: a buyer calls a higher-id seller, and a seller invited by a
  # higher-id buyer calls that buyer back. Calls never run toward a lower id, so
  # concurrent checkouts cannot wait on each other in a cycle.
  @impl true
  def handle_call({:vending, {:vending_purchase, buyer, shop_id, rows}}, _from, state) do
    VendingHandler.handle_purchase(state, buyer, shop_id, rows)
  end

  @impl true
  def handle_call({:vending, {:settle_purchase, request_id, seller}}, _from, state) do
    VendingHandler.handle_settle(state, request_id, seller)
  end

  @impl true
  def handle_call({:trade_call, {:deliver_request, invite}}, _from, state) do
    TradeHandler.handle_deliver_request(invite, state)
  end

  @impl true
  def handle_call({:trade_call, {:accept, acceptor}}, _from, state) do
    TradeHandler.handle_accept(acceptor, state)
  end

  # NPC: the single-writer script-effect seam. An NPC interaction process (or
  # MvpReward) applies a state mutation (pay_zeny / give_item / delitem /
  # set_char_var / ...) against this authoritative session. Replies with the
  # fresh game_state or an error; on success the new game_state is also
  # published to the unit registry. The other `:npc` message,
  # `{:run_attached_event, ...}`, is a cast - see the handle_cast clauses.
  @impl true
  def handle_call({:npc, {:script_apply, op}}, _from, state) do
    ScriptEffectHandler.handle_script_apply(op, state)
  end

  def handle_call({:npc, {:detach_script, interaction_pid}}, _from, state) do
    {:reply, :ok, NpcInteractionHandler.detach_script(interaction_pid, state)}
  end

  def handle_call({:npc, {:attach_script, interaction_pid, gid, force?}}, from, state) do
    NpcInteractionHandler.handle_attach_script(state, from, interaction_pid, gid, force?)
  end

  @impl true
  def terminate(_reason, {:incoming, _, _}), do: :ok
  def terminate(_reason, %Relay{} = relay), do: Relay.terminate(relay)

  def terminate(
        reason,
        %{game_state: _game_state, connection_monitor_ref: connection_monitor_ref} = state
      ) do
    state = Handoff.abandon(state)
    state = Handoff.write_owed(state)
    state = run_timer_quit(state)
    state = SkillTextInputHandler.clear(state)
    state = SkillHandler.cancel_deferred(state)
    state = SpiritSphereHandler.discard(state)
    :ok = DelayedHit.drop_all()

    game_state = FameHandler.drain(nil, state.game_state)
    game_state = PlayerState.clear_pending_forced_movement(game_state)
    state = %{state | game_state: game_state}
    if connection_monitor_ref, do: Process.demonitor(connection_monitor_ref, [:flush])
    state = HomunculusCommandHandler.terminate(state)
    :ok = PetLifecycleHandler.terminate(state)
    state = TradeHandler.cancel_if_trading(state, :disconnected)
    state = SocialHandler.refuse_pending(state)
    game_state = state.game_state

    # Tear down an open vending shop so the registry entry + board don't leak;
    # a no-op when this session isn't vending.
    VendingHandler.close_shop(state, :disconnected)

    # Save final position to database (synchronous to ensure it's persisted)
    flag? = Handoff.flag_reader(state)
    {map, x, y} = PlayerState.saved_point(game_state, flag?)
    CharacterPersistence.update_position(game_state.character_id, x, y, map)

    looks = Costumes.worn_looks(game_state, flag?)
    CharacterPersistence.update_looks(game_state.character_id, looks)

    if game_state.party_id > 0 do
      PartySync.sync(game_state, online: false)
    end

    if game_state.guild_id > 0 do
      GuildSync.sync(game_state, online: false)
    end

    StatusInterpreter.end_unsaved_statuses(:player, game_state.character_id)
    state = SitHandler.stand_for_removal(state)
    state = apply_pending_vitals(state, NpcInteractionHandler.continuation_pending?(state))
    state = SkillHandler.save_waiting_movement(state)
    game_state = WaitingRoomHandler.leave_if_in_room(state.game_state)
    TouchHandler.leave_all(game_state)
    WarpHandler.leave_current_map(game_state, DespawnReason.logged_out())

    Lifecycle.publish_departure(
      :player,
      game_state.character_id,
      game_state.map_name,
      departure_reason(reason)
    )

    # Unsaved statuses ended above; persist the rest, then end them all
    # through their end logic while the player is still registered.
    StatusPersistence.save_statuses(game_state.character_id)
    SkillCooldownPersistence.save_cooldowns(game_state)
    StatusInterpreter.end_removed_unit_statuses(:player, game_state.character_id)

    # Clean up player data (only if this process still owns the registry entry)
    UnitRegistry.unregister_player(game_state.character_id, self())

    :ok
  end

  # In the reference, logout runs the attached timer's quit handler first,
  # so an `OnTimerQuit` label sees the player still in the world and its
  # effects are saved with the player. The label runs in its own interaction,
  # so this session serves its player commands here until it ends or the wait gives up.
  defp run_timer_quit(state) do
    case NpcTimerHandler.quit(state) do
      {state, nil} -> state
      {state, pid} -> serve_timer_quit(state, pid, Process.monitor(pid))
    end
  end

  defp serve_timer_quit(state, pid, ref) do
    receive do
      {:DOWN, ^ref, :process, ^pid, _reason} ->
        state

      {:"$gen_call", from, {:npc, {:script_apply, op}}} ->
        {:reply, reply, state} = ScriptEffectHandler.handle_script_apply(op, state)
        GenServer.reply(from, reply)
        serve_timer_quit(state, pid, ref)

      {:"$gen_call", from, {:npc, {:detach_script, interaction_pid}}} ->
        GenServer.reply(from, :ok)
        serve_timer_quit(NpcInteractionHandler.detach_script(interaction_pid, state), pid, ref)

      {:send, _channel, _payload} = frame ->
        state |> Handoff.send_frame(frame) |> serve_timer_quit(pid, ref)
    after
      @timer_quit_timeout_ms ->
        Process.demonitor(ref, [:flush])
        Process.exit(pid, :kill)
        state
    end
  end

  # End logic run during a logout (Berserk's HP penalty) sets this session's
  # vitals by a cast it would never handle; they are written before the save,
  # or left to the waiting cast move's one save.
  defp apply_pending_vitals(state, move_waiting?) do
    receive do
      {:"$gen_cast", {:unit, {:set_vitals, opts}}} ->
        {:noreply, state} =
          HealthHandler.set_vitals(opts, state, if(move_waiting?, do: :unsaved, else: []))

        apply_pending_vitals(state, move_waiting?)
    after
      0 -> state
    end
  end

  defp stop_after_swing(%{parked_swing: parked} = state) when not is_nil(parked) do
    state = Handoff.abandon(state)
    # Logout is irrevocable. Give the holder one linger interval, even if the next hand parks too.
    SessionTimers.send_after({:logout, :parked_expired}, @linger_ms)
    CombatActionHandler.defer_input(state, &stop_after_swing/1)
  end

  defp stop_after_swing(state), do: {:stop, :normal, state}

  defp monitor_directory(state, entry) do
    %{state | directory_entry: entry, directory_monitor_ref: Process.monitor(entry)}
  end

  defp recover_directory(state, {:name_conflict, _, _, _}), do: {:stop, :normal, state}

  defp recover_directory(state, _reason) do
    case Directory.register(state.game_state) do
      {:ok, entry} -> {:noreply, monitor_directory(state, entry)}
      {:error, :already_online} -> {:stop, :normal, state}
    end
  end

  # Hold presence before a disconnect: the connection's DOWN can reach its
  # entry before it reaches the session.
  defp bind_presence(:login, player) do
    SessionManager.set_user_online(
      player.account_id,
      :zone_server,
      player.character_id,
      player.map_name
    )
  end

  defp bind_presence(mode, %{character_id: id, account_id: account}) do
    case SessionManager.get_online_user(account) do
      {:ok, %{character_id: ^id, server_type: :zone_server} = user} ->
        SessionManager.rebind_online(account, user, self())

      _ when is_nil(mode) ->
        :ok

      _ ->
        {:error, :not_found}
    end
  end

  defp departure_reason(:normal), do: :disconnect
  defp departure_reason(_reason), do: :termination

  defp register_player(%PlayerState{} = game_state),
    do: UnitRegistry.register_player(game_state, self())
end
