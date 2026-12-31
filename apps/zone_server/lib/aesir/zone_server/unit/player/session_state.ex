defmodule Aesir.ZoneServer.Unit.Player.SessionState.PendingSkillTextInput do
  @moduledoc false

  use TypedStruct

  alias Aesir.ZoneServer.Mmo.Skill.Active

  typedstruct enforce: true do
    field :request_id, non_neg_integer()
    field :skill_id, non_neg_integer()
    field :level, pos_integer()
    field :target, Active.target()
    field :timer_ref, reference()
  end
end

defmodule Aesir.ZoneServer.Unit.Player.SessionState do
  @moduledoc """
  The `PlayerSession` GenServer state: the authoritative `PlayerState` game
  state plus the process-level bookkeeping the session needs but the game state
  must not carry (connection wiring, owned equip statuses, the single-dialog
  interaction lock, pending invites, and accepted trade handle).

  All handlers thread this struct as their session state. Optional slots default
  to `nil`; equip-status ownership starts empty and `homunculus_runtime` starts as
  a fresh `Runtime`.
  Handlers set and clear optional slots with struct updates rather than dynamic map keys.

  `canlog_at` is the monotonic ms of the player's last combat action (see
  `Aesir.ZoneServer.Unit.Player.Logout`), `nil` before any. `lingering` is the
  token of the pending disconnect linger, `nil` while connected.

  `input_at` is the monotonic ms an owner input queued behind a parked swing
  arrived, set only while that input is replayed, so the time checks it meets
  read its arrival rather than the replay; `nil` otherwise.

  `regen_timing` is the natural regeneration timing (`NaturalHeal.Timing`), and
  `castle_regen_map` the guild castle map on which the player's last landing or
  warp granted the castle regeneration bonus (their guild owned it), `nil` when
  none; the bonus applies only while the player is still on that map.
  `equip_regen_generation` is the `Stats.generation` the equipment regen
  intervals were last advanced under.

  `map_move_hold` is set while `WarpHandler.holding_map_move/3` runs: `:holding`
  until a warp inside it holds its `MapMove` back, `:pending` after; `nil`
  otherwise.

  `handoff` is the player's move to another zone node, from the ticket until this
  session gives the character up or logs it out; `nil` otherwise.
  """

  use TypedStruct

  alias Aesir.Commons.GameMode
  alias Aesir.Net.VendingBuy
  alias Aesir.Net.VendingPurchaseResult
  alias Aesir.ZoneServer.Navigation.Session, as: NavigationSession
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Pet.PetState
  alias Aesir.ZoneServer.Unit.Pet.Runtime, as: PetRuntime
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcEventQueue
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcTimerHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Timing
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats

  alias __MODULE__.PendingSkillTextInput

  @typedoc "The interaction pid, its monitor (absent in transit) and the NPC gid."
  @type interaction_lock :: {pid(), reference() | nil, non_neg_integer()}

  @typedoc """
  A dialog held beneath the running one (rAthena's `st->bk_st`): its lock and
  the item-use flag its script had (`st->npc_item_flag`).
  """
  @type dialog_backup :: {interaction_lock(), boolean() | nil}

  @typedoc """
  A script waiting to attach to the player while the script holding them is
  between two waits (rAthena only ever attaches over a script that waits):
  a timer label to start from the state the player has then, or a running
  script asking through `PlayerSession.attach_script/4`, answered once it
  attaches; or the rest of a move to run once that script yields.
  """
  @type dialog_attach ::
          {:start, (map() -> {:ok, pid()} | {:error, term()}), non_neg_integer()}
          | {:reply, GenServer.from(), pid(), non_neg_integer()}
          | {:continue, :cast | :touch, (map() -> map())}

  # Synthetic gid stamped on skill-triggered dialogs (AC_MAKINGARROW's crafting
  # menu). Outside every real unit-id range (warps 0x4000_0000.., NPCs
  # 0x5000_0000..0x57FF_FFFF) so it can never collide with a spawned unit; the
  # client only echoes it back on NpcInteract.
  @system_dialog_gid 0x6000_0000

  @typedoc "The `PlayerSession` GenServer state."
  typedstruct do
    field :game_state, PlayerState.t(), enforce: true
    field :connection_pid, pid() | nil, enforce: true
    field :parked_swing, map()
    field :warmth, map()
    field :connection_monitor_ref, reference()
    field :directory_entry, pid()
    field :directory_monitor_ref, reference()
    # The worn rows whose put-on script ran, by row id, with the refine they
    # ran at, and the unequip scripts of the equipment last reconciled.
    field :put_on_items, %{pos_integer() => non_neg_integer()}, default: %{}

    field :applied_unequip_effects, %{Stats.unequip_source_key() => Stats.unequip_cleanup()},
      default: %{}

    field :interaction_lock, interaction_lock()
    field :dialog_backups, [dialog_backup()], default: []
    field :dialog_running?, boolean(), default: false
    field :dialog_attaches, [dialog_attach()], default: []
    field :npc_item_flag, boolean()
    field :npc_item_flag_on_resume, {:resume, boolean() | nil}
    field :work_in_progress, boolean(), default: false
    field :progress_bar, progress_bar()
    field :npc_shop, non_neg_integer()

    field :vending_setup, %{
      setup_id: String.t(),
      level: pos_integer(),
      sp_spent: non_neg_integer()
    }

    field :vending_purchase, vending_purchase()
    field :pending_skill_text_input, PendingSkillTextInput.t()
    field :pending_skill_menu, map()

    field :pending_item_skill, %{
      required(:skill_id) => integer(),
      required(:level) => pos_integer(),
      required(:keep_requirement?) => boolean(),
      optional(:item_index) => non_neg_integer(),
      optional(:item_nameid) => pos_integer()
    }

    field :deferred_skill_result, map()
    field :step_action, step_action()
    field :equip_lock_until, integer()

    field :pending_party_invite, %{
      party_id: pos_integer(),
      inviter_char_id: pos_integer(),
      owner: pid()
    }

    field :pending_trade_invite, %{
      requester_char_id: integer(),
      requester_pid: pid(),
      requester_name: String.t(),
      token: reference(),
      expires_at: integer()
    }

    field :trade, %{pid: pid(), monitor: reference() | nil, partner_char_id: integer()}

    field :pending_guild_invite, %{
      guild_id: pos_integer(),
      inviter_char_id: pos_integer(),
      owner: pid()
    }

    field :pending_alliance_request, map()
    field :social_requests, %{reference() => social_request()}, default: %{}

    field :guild_storage_ctx, %{
      guild_id: non_neg_integer(),
      char_id: non_neg_integer(),
      session_pid: pid(),
      capacity: pos_integer()
    }

    field :quest_info_display,
          %{
            map: String.t() | nil,
            shown: %{non_neg_integer() => {non_neg_integer(), non_neg_integer()}}
          },
          default: %{map: nil, shown: %{}}

    field :homunculus, HomunculusState.t()
    field :homunculus_runtime, Runtime.t(), default: %Runtime{private_dirty: false}
    # The Homunculus as it last stood in the world before it left it (vaporized,
    # killed off-map): its pending hits land from there.
    field :departed_homunculus, HomunculusState.t()
    field :pet, PetState.t()
    field :pet_runtime, PetRuntime.t(), default: %PetRuntime{}
    field :navigation, NavigationSession.t()
    field :canlog_at, integer()
    field :input_at, integer()
    field :lingering, reference()
    field :npc_event_queue, [NpcEventQueue.event()], default: []
    field :npc_timer, NpcTimerHandler.slot()
    field :regen_timing, Timing.t(), default: %Timing{}
    field :castle_regen_map, String.t()
    field :equip_regen_generation, non_neg_integer()
    field :map_move_hold, :holding | :pending
    field :handoff, Handoff.t()

    field :swing_landing, %{
      swing: reference(),
      epoch: non_neg_integer(),
      correction: {String.t(), integer(), integer()} | nil
    }
  end

  @typedoc """
  An invite or alliance request this player sent that the target's session has
  not answered yet: what it was, the name its acknowledgement carries and the
  timer that gives up on it. Keyed by the reference the answer names.
  """
  @type social_request :: %{
          kind: :party_invite | :guild_invite | :alliance_request,
          target_name: String.t(),
          timer: reference()
        }

  @typedoc """
  The buyer's latest vending checkout: its request ID and canonical payload
  (`{vendor_unit_id, shop_id, items}`), the result once settled (`nil` while in
  flight), and the monitor on an invited seller session while it settles.
  """
  @type vending_purchase :: %{
          optional(:seller_pid) => pid(),
          request_id: pos_integer(),
          payload: {non_neg_integer(), String.t(), [VendingBuy.t()]},
          result: VendingPurchaseResult.t() | nil,
          monitor: reference() | nil
        }

  @typedoc """
  A skill use remembered while the player walks, tried again half a step after
  each cell the walk enters: the skill, its level, the target it was aimed at,
  the attack target to resume, the group of a clicked skill unit (`nil` for any
  other target), the map it was made on and the pending retry.
  """
  @type step_action :: %{
          skill_id: integer(),
          level: pos_integer(),
          target: term(),
          combat_target_id: integer() | nil,
          unit_group: non_neg_integer() | nil,
          map_name: String.t(),
          timer: reference() | nil
        }

  @typedoc "A script's progress bar over the player: its NPC and when it fills (monotonic ms)."
  @type progress_bar :: %{npc_gid: non_neg_integer(), deadline: integer()}

  @doc "Whether a script dialog or a pending skill text input holds the player."
  @spec interaction_blocked?(map()) :: boolean()
  def interaction_blocked?(state) do
    in_script?(state) or not is_nil(Map.get(state, :pending_skill_text_input))
  end

  @doc """
  Whether a script holds the player (the interaction lock, a skill-staged
  dialog included). This, and not a pending skill text input, is what makes
  the player busy for NPC events and the touch click fallback.
  """
  @spec in_script?(map()) :: boolean()
  def in_script?(state), do: not is_nil(Map.get(state, :interaction_lock))

  @doc """
  The NPC gid of a skill-staged dialog (Arrow Crafting's list). Such a dialog
  holds the interaction lock but is the skill's menu, not an NPC script.
  """
  @spec system_dialog_gid() :: non_neg_integer()
  def system_dialog_gid, do: @system_dialog_gid

  @doc """
  Whether an NPC script holds the player in a dialog. A skill-staged dialog is
  the skill's menu and does not count.
  """
  @spec npc_dialog?(map()) :: boolean()
  def npc_dialog?(state) do
    case Map.get(state, :interaction_lock) do
      {_pid, _ref, @system_dialog_gid} -> false
      nil -> false
      _lock -> true
    end
  end

  @doc """
  Holds the player in the NPC script dialog `lock`. The script starts with the
  mode's default item-use flag, whatever an earlier script set, and runs
  until it first waits for the player (`dialog_running?`).
  """
  @spec hold_npc_dialog(map(), interaction_lock()) :: map()
  def hold_npc_dialog(state, lock),
    do:
      Map.merge(state, %{
        interaction_lock: lock,
        npc_item_flag: nil,
        npc_item_flag_on_resume: nil,
        dialog_running?: true
      })

  @doc """
  Holds the player in the script dialog `lock` even when another script holds
  it already. As in the reference, a script can attach over an open dialog:
  the open one is kept beneath (`dialog_backups`, top first) with its script's
  item-use flag, and the new script starts with the default flag. A free player
  is simply held (`hold_npc_dialog/2`).
  """
  @spec take_over_npc_dialog(map(), interaction_lock()) :: map()
  def take_over_npc_dialog(state, lock) do
    case Map.get(state, :interaction_lock) do
      nil ->
        hold_npc_dialog(state, lock)

      current ->
        backups = [{current, script_item_flag(state)} | Map.get(state, :dialog_backups, [])]
        state |> hold_npc_dialog(lock) |> Map.put(:dialog_backups, backups)
    end
  end

  @doc """
  Ends the running dialog's hold on the player when its script ends or
  detaches. The dialog beneath it, if any, holds the player again (`:restored`),
  waiting for the player as it was. Its script's item-use flag only comes back
  when that dialog resumes on the player's next answer (`resume_npc_dialog/1`);
  the flag the ended script left applies until then. With nothing beneath,
  the player is free (`:released`).
  """
  @spec end_npc_dialog(map()) :: {:restored | :released, map()}
  def end_npc_dialog(state) do
    case Map.get(state, :dialog_backups, []) do
      [{lock, flag} | rest] ->
        {:restored,
         Map.merge(state, %{
           interaction_lock: lock,
           dialog_backups: rest,
           dialog_running?: false,
           npc_item_flag_on_resume: {:resume, flag}
         })}

      [] ->
        {:released,
         Map.merge(state, %{
           interaction_lock: nil,
           dialog_running?: false,
           npc_item_flag: nil,
           npc_item_flag_on_resume: nil
         })}
    end
  end

  @doc """
  Resumes the running dialog on the player's answer: its script runs again
  until its next wait, and a dialog restored from beneath another takes its
  own script's item-use flag back, as the reference reloads
  `st->npc_item_flag` each time a script attaches.
  """
  @spec resume_npc_dialog(map()) :: map()
  def resume_npc_dialog(state) do
    state = Map.put(state, :dialog_running?, true)

    case Map.get(state, :npc_item_flag_on_resume) do
      {:resume, flag} -> Map.merge(state, %{npc_item_flag: flag, npc_item_flag_on_resume: nil})
      nil -> state
    end
  end

  # The item-use flag of the script holding the player: one restored but not
  # resumed yet still owns the flag it is waiting to take back.
  @spec script_item_flag(map()) :: boolean() | nil
  defp script_item_flag(state) do
    case Map.get(state, :npc_item_flag_on_resume) do
      {:resume, flag} -> flag
      nil -> Map.get(state, :npc_item_flag)
    end
  end

  @doc "Whether a skill-staged dialog (the skill's own menu) is open."
  @spec system_dialog?(map()) :: boolean()
  def system_dialog?(state),
    do: match?({_pid, _ref, @system_dialog_gid}, Map.get(state, :interaction_lock))

  @doc """
  Whether the NPC script holding the player lets it use items and self skills.
  Each script starts with the mode's default, allowed in pre-renewal and
  refused in renewal, until it enables or disables item use itself.
  """
  @spec npc_item_flag?(map()) :: boolean()
  def npc_item_flag?(state) do
    case Map.get(state, :npc_item_flag) do
      nil -> GameMode.mode() == :pre_renewal
      flag -> flag
    end
  end

  @doc """
  The monotonic ms the owner input being handled arrived: its recorded arrival
  when it is replayed behind a parked swing, otherwise now. Request checks
  against a delay or a window read it, so a replay is judged as it arrived.
  """
  @spec input_time(map()) :: integer()
  def input_time(state), do: Map.get(state, :input_at) || System.monotonic_time(:millisecond)

  @doc """
  Whether a work in progress blocks the player's skill, item and NPC requests:
  a script's progress bar or a labelled skill menu still awaiting its answer.
  """
  @spec work_in_progress?(map()) :: boolean()
  def work_in_progress?(state),
    do: Map.get(state, :work_in_progress, false) or menu_work_in_progress?(state)

  @doc "Starts a script's progress bar for `npc_gid`, filling `seconds` from now, and holds the work flag."
  @spec hold_progress_bar(map(), non_neg_integer(), non_neg_integer()) :: map()
  def hold_progress_bar(state, npc_gid, seconds) do
    deadline = System.monotonic_time(:millisecond) + seconds * 1000

    Map.merge(state, %{
      progress_bar: %{npc_gid: npc_gid, deadline: deadline},
      work_in_progress: true
    })
  end

  @doc "Ends the progress bar and releases the work flag."
  @spec release_progress_bar(map()) :: map()
  def release_progress_bar(state),
    do: Map.merge(state, %{progress_bar: nil, work_in_progress: false})

  @doc "Whether an NPC shop window is open (its synthetic gid is held)."
  @spec npc_shop_open?(map()) :: boolean()
  def npc_shop_open?(state), do: Map.get(state, :npc_shop) != nil

  @doc "The menu that holds other actions. A cosmetic choice can be replaced freely."
  @spec blocking_skill_menu(map()) :: map() | nil
  def blocking_skill_menu(%{pending_skill_menu: %{context: %{nonblocking: true}}}), do: nil
  def blocking_skill_menu(state), do: Map.get(state, :pending_skill_menu)

  @doc "Whether a labelled menu's client skill/NPC work flag remains held."
  @spec menu_work_in_progress?(map()) :: boolean()
  def menu_work_in_progress?(state) do
    case blocking_skill_menu(state) do
      %{kind: :OPTIONS} = menu -> Map.get(menu, :work_in_progress?, true)
      _ -> false
    end
  end
end
