defmodule Aesir.ZoneServer.Script.Dsl.Quest do
  @moduledoc """
  Quest-log buildins for the script DSL: accept, erase, complete, and swap
  quests through the session seam, plus pure reads over the ctx snapshot.

  Imported into scripts via the `Aesir.ZoneServer.Script.Dsl` facade.
  """

  import Aesir.ZoneServer.Script.Dsl.Internal, only: [apply_op: 2, no_player!: 2]

  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Player.QuestLog
  alias Aesir.ZoneServer.Unit.Player.QuestLog.Giver

  # The reference's quest check type ids, in id order.
  @quest_check_types [:havequest, :playtime, :hunting]

  @doc """
  Accepts quest `quest_id` through the session seam (`setquest`, `quest_add`),
  recording the calling NPC as its giver. Halts `:already_started`/`:unknown_quest`
  when the quest is already held or absent from `quest_db`, leaving the log
  untouched.
  """
  @spec setquest(Ctx.t(), QuestLog.quest_id()) :: Ctx.t()
  def setquest(%Ctx{status: {:error, _}} = ctx, _quest_id), do: ctx
  def setquest(%Ctx{} = ctx, quest_id), do: apply_op(ctx, {:setquest, quest_id, giver(ctx)})

  @doc """
  Removes quest `quest_id` from the log through the session seam (`erasequest`,
  `quest_delete`). Halts `:not_started` when the quest isn't held.
  """
  @spec erasequest(Ctx.t(), QuestLog.quest_id()) :: Ctx.t()
  def erasequest(%Ctx{status: {:error, _}} = ctx, _quest_id), do: ctx
  def erasequest(%Ctx{} = ctx, quest_id), do: apply_op(ctx, {:erasequest, quest_id})

  @doc """
  Forces quest `quest_id` to `:complete` through the session seam
  (`completequest`, `quest_update_status`), preserving its counters. Halts
  `:not_started` when the quest isn't active/inactive.
  """
  @spec completequest(Ctx.t(), QuestLog.quest_id()) :: Ctx.t()
  def completequest(%Ctx{status: {:error, _}} = ctx, _quest_id), do: ctx
  def completequest(%Ctx{} = ctx, quest_id), do: apply_op(ctx, {:completequest, quest_id})

  @doc """
  Atomically swaps active/inactive quest `old_id` for fresh quest `new_id`
  through the session seam (`changequest`, `quest_change`); the new quest's
  giver is the calling NPC. Halts on any of `QuestLog.change/5`'s error
  reasons, leaving the log untouched.
  """
  @spec changequest(Ctx.t(), QuestLog.quest_id(), QuestLog.quest_id()) :: Ctx.t()
  def changequest(%Ctx{status: {:error, _}} = ctx, _old_id, _new_id), do: ctx

  def changequest(%Ctx{} = ctx, old_id, new_id),
    do: apply_op(ctx, {:changequest, old_id, new_id, giver(ctx)})

  @doc """
  Checks quest `quest_id`'s state, `mode` defaulting to `:havequest`
  (`checkquest`, `QuestLog.check/4`). Pure read over the ctx snapshot; a
  never-started quest returns `-1` - the normal "not started yet" branch, not
  an error. A numeric `mode` is the reference's check type id (`0` have, `1`
  play time, `2` hunting); any other id returns `-1`.
  """
  @spec checkquest(Ctx.t(), QuestLog.quest_id(), :havequest | :playtime | :hunting | integer()) ::
          -1 | 0 | 1 | 2
  def checkquest(ctx, quest_id, mode \\ :havequest)

  def checkquest(%Ctx{game_state: nil} = ctx, _quest_id, _mode),
    do: no_player!(ctx, "checkquest/3")

  def checkquest(%Ctx{} = ctx, quest_id, mode) when mode in 0..2,
    do: checkquest(ctx, quest_id, Enum.at(@quest_check_types, mode))

  def checkquest(%Ctx{}, _quest_id, mode) when is_integer(mode), do: -1

  def checkquest(%Ctx{game_state: gs}, quest_id, mode),
    do: QuestLog.check(gs.quest_log, quest_id, mode, System.os_time(:second))

  @doc """
  Alias of `checkquest/2,3` over the same `QuestLog.check/4` core (rAthena
  `questprogress`).
  """
  @spec questprogress(Ctx.t(), QuestLog.quest_id(), :havequest | :playtime | :hunting | integer()) ::
          -1 | 0 | 1 | 2
  def questprogress(ctx, quest_id, mode \\ :havequest)
  def questprogress(%Ctx{} = ctx, quest_id, mode), do: checkquest(ctx, quest_id, mode)

  @doc """
  Whether quest `quest_id` has been begun: `0` never, `1` inactive/active, `2`
  complete (`isbegin_quest`, `QuestLog.is_begin/2`).
  """
  @spec isbegin_quest(Ctx.t(), QuestLog.quest_id()) :: 0 | 1 | 2
  def isbegin_quest(%Ctx{game_state: nil} = ctx, _quest_id),
    do: no_player!(ctx, "isbegin_quest/2")

  def isbegin_quest(%Ctx{game_state: gs}, quest_id), do: QuestLog.is_begin(gs.quest_log, quest_id)

  @spec giver(Ctx.t()) :: Giver.t() | nil
  defp giver(%Ctx{npc_gid: nil}), do: nil

  defp giver(%Ctx{npc_gid: gid}) do
    case NpcRegistry.module_for_unit(gid) do
      {:ok, {_module, %Placement{map: map}}} when map in [nil, "", "-"] -> nil
      {:ok, {_module, %Placement{} = placement}} -> placement_giver(placement)
      :error -> nil
    end
  end

  @spec placement_giver(Placement.t()) :: Giver.t()
  defp placement_giver(%Placement{name: name, map: map, x: x, y: y}) do
    [display_name | _unique] = String.split(name, "#", parts: 2)
    %Giver{name: display_name, map: map, x: x, y: y}
  end
end
