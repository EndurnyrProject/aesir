defmodule Aesir.ZoneServer.Script.Dsl.Internal do
  @moduledoc false

  # Shared plumbing for the Dsl domain modules. Not part of the script import
  # surface — only `Dsl.*` domain modules may call this. A helper lives here
  # only when two or more domains need it; single-domain helpers stay private
  # in their domain module.

  require Logger

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Routes a state-mutating op through the single-writer session, then folds
  the authoritative state back into ctx. Item-script balance assignments, grants,
  deletion, posture and warps thread the owning session inline. NPC and
  item-menu interactions use a cross-process call, never a self-call. A refused
  op is a failed command: the script goes on with the ctx unchanged (`Ctx.fail/3`), unless the
  caller passes `:halt` for a command whose refusal ends the script. A
  detached ctx has no session to call, so it halts `:no_player` (the script
  ends) instead.
  """
  @spec apply_op(Ctx.t(), ScriptEffectHandler.op(), :fail | :halt) :: Ctx.t()
  def apply_op(ctx, op, on_error \\ :fail)

  def apply_op(%Ctx{source: {:item, _}, session_state: state} = ctx, op, on_error)
      when not is_nil(state) and
             elem(op, 0) in [:set_zeny, :give_item, :delitem, :stand, :warp] do
    {reply, ctx} = Ctx.update_session(ctx, &ScriptEffectHandler.apply_op(op, &1))

    case reply do
      {:ok, _game_state} -> ctx
      {:error, reason} when on_error == :halt -> Ctx.halt(ctx, reason)
      {:error, reason} -> Ctx.fail(ctx, elem(op, 0), reason)
    end
  end

  def apply_op(%Ctx{session_pid: nil} = ctx, _op, _on_error), do: Ctx.halt(ctx, :no_player)

  def apply_op(%Ctx{session_pid: session_pid} = ctx, op, on_error) do
    case PlayerSession.script_apply(session_pid, op) do
      {:ok, game_state} -> %{ctx | game_state: game_state}
      {:error, reason} when on_error == :halt -> Ctx.halt(ctx, reason)
      {:error, reason} -> Ctx.fail(ctx, elem(op, 0), reason)
    end
  end

  @doc """
  Finds the online player of an account on any zone. This node's own account
  index answers first, so a player who lives here costs one table read.
  """
  @spec account_player(integer()) :: {:ok, Directory.entry()} | {:error, :not_online}
  def account_player(account_id) do
    case UnitRegistry.get_char_id_by_account(account_id) do
      {:ok, char_id} -> Directory.whereis(char_id)
      {:error, :not_found} -> Directory.by_account(account_id)
    end
  end

  @doc """
  The current state and session of an account's online player, read on the node
  where that player lives, so an identity whose session ended is offline.
  """
  @spec account_view(integer()) :: {:ok, {PlayerState.t(), pid()}} | {:error, :not_online}
  def account_view(account_id) do
    with {:ok, %{char_id: char_id}} <- account_player(account_id), do: Directory.view(char_id)
  end

  @doc """
  Applies `op` in the session of a player other than the attached one, on any
  zone. A session that ended answers `:not_online`. A lost reply answers
  `:unconfirmed`: the op may have run, so it is never sent again.
  """
  @spec apply_to_player(pid(), ScriptEffectHandler.op()) :: ScriptEffectHandler.reply()
  def apply_to_player(pid, op) do
    PlayerSession.script_apply(pid, op)
  catch
    :exit, {reason, {GenServer, :call, _args}} when reason in [:noproc, :normal, :shutdown] ->
      {:error, :not_online}

    :exit, {{:shutdown, _reason}, {GenServer, :call, _args}} ->
      {:error, :not_online}

    :exit, {:timeout, {GenServer, :call, _args}} ->
      {:error, :unconfirmed}

    :exit, {{:nodedown, _node}, {GenServer, :call, _args}} ->
      {:error, :unconfirmed}
  end

  @doc """
  Ends the script for a command that needs a player when none is attached,
  logging the command as the reference does ("player not attached"). Reads
  return bare values, not a `Ctx`, so the end is the `Ctx.halt/2` throw rather
  than a returned status.
  """
  @spec no_player!(Ctx.t(), String.t()) :: no_return()
  def no_player!(%Ctx{} = ctx, op) do
    Logger.error("#{op}: player not attached")
    Ctx.halt(ctx, :no_player)
  end

  @doc "Clamps `value` into `0..max` (look values, HP/SP deltas)."
  @spec clamp(integer(), non_neg_integer()) :: non_neg_integer()
  def clamp(value, max), do: value |> min(max) |> max(0)

  @doc "Resolves a skill id or catalog name atom to `{:ok, id}` or `{:error, :unknown_skill}`."
  @spec resolve_skill_id(integer() | atom()) :: {:ok, integer()} | {:error, :unknown_skill}
  def resolve_skill_id(skill_id) when is_integer(skill_id), do: {:ok, skill_id}

  def resolve_skill_id(name) when is_atom(name) do
    case Catalog.by_name(name) do
      {:ok, definition} -> {:ok, definition.id}
      :error -> {:error, :unknown_skill}
    end
  end

  @doc """
  The player's current level (learned or granted) of `skill` (id or catalog
  name atom); `0` for an unknown skill or name (the `getskilllv` core).
  """
  @spec skill_level(PlayerState.t(), integer() | atom()) :: non_neg_integer()
  def skill_level(gs, skill) do
    case resolve_skill_id(skill) do
      {:ok, skill_id} -> PlayerStats.skill_level(gs.stats, skill_id)
      {:error, _reason} -> 0
    end
  end

  @doc "The Aesir equip location for an rAthena `equip_index` ordinal, or `nil`."
  @spec equip_slot_location(integer()) :: atom() | nil
  def equip_slot_location(slot) when is_integer(slot) and slot >= 0,
    do: Enum.at(EquipLocation.equip_index_order(), slot)

  def equip_slot_location(_slot), do: nil

  @doc "The item worn at `location`, or `nil`."
  @spec equipped_in_slot(Inventory.t(), atom()) :: InventoryItem.t() | nil
  def equipped_in_slot(inventory, location) do
    inventory
    |> Inventory.equipped_items()
    |> Enum.find_value(fn {_index, %InventoryItem{equip: equip} = item} ->
      if location in EquipLocation.bitmask_to_location_atoms(equip), do: item
    end)
  end

  @doc """
  The item worn in `slot` together with its definition, or `nil` when the
  slot is unknown/empty. Shared by every equip-read buildin.
  """
  @spec fetch_equipped(Ctx.t(), integer()) :: {InventoryItem.t(), ItemDefinition.t()} | nil
  def fetch_equipped(%Ctx{game_state: gs}, slot) do
    with location when not is_nil(location) <- equip_slot_location(slot),
         %InventoryItem{nameid: nameid} = item <- equipped_in_slot(gs.inventory, location),
         {:ok, item_def} <- ItemManagement.get_item_by_id(nameid) do
      {item, item_def}
    else
      _ -> nil
    end
  end

  @doc """
  The `{inventory_index, item}` worn in `slot`, or `nil` when the slot is
  unknown or empty. Used by `delequip` to address the session's row.
  """
  @spec equipped_index(Ctx.t(), integer()) :: {non_neg_integer(), InventoryItem.t()} | nil
  def equipped_index(%Ctx{game_state: gs}, slot) do
    case equip_slot_location(slot) do
      nil -> nil
      location -> find_equipped_entry(gs.inventory, location)
    end
  end

  @doc "The `{inventory_index, item}` worn at `location`, or `nil`."
  @spec find_equipped_entry(Inventory.t(), atom()) ::
          {non_neg_integer(), InventoryItem.t()} | nil
  def find_equipped_entry(inventory, location) do
    Enum.find_value(Inventory.equipped_items(inventory), fn {index,
                                                             %InventoryItem{equip: equip} = item} ->
      if location in EquipLocation.bitmask_to_location_atoms(equip), do: {index, item}
    end)
  end
end
