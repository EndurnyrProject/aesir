defmodule Aesir.ZoneServer.Mmo.Skill.TaekwonMission do
  @moduledoc """
  A TaeKwon's Mission: the monster to hunt and how many of it the holder has
  killed (`mob_id` 0 is no mission).

  The Taekwon Mission skill keeps a target that has kills counted; without
  kills it keeps it 99 times in 100 and otherwise draws a new one, as it does
  for a holder without a target. A drawn target starts at no kills. A draw
  with no monster changes nothing.

  A final kill of the target, credited to its holder, counts it (the count is a
  byte and wraps from 255 to 0). From the hundredth kill on, each counted kill
  draws a replacement target; one that finds a monster completes the Mission:
  the replacement starts at no kills and the holder earns 1 fame point.

  The two values are stored as the character's own columns, written when the
  reference writes them: an assignment stores only the target, a counted kill
  only the count, a completion both, and a stat reset only clears the target,
  so the stored count is the last one a kill wrote.
  A character of the TaeKwon lineage (TaeKwon, Star Gladiator, Soul Linker and
  their later and baby versions) loads both at login; any other loads none.
  """

  use TypedStruct

  import Bitwise

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.TaekwonMissionInfo
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Network.MessageRouter

  typedstruct do
    @typedoc "A Mission target and its kill count (a zero `mob_id` is no mission)."
    field :mob_id, non_neg_integer(), default: 0
    field :count, 0..255, default: 0
  end

  @typedoc "The outcome of a Taekwon Mission cast."
  @type assignment :: {:assigned, t()} | {:refused, t()} | :unavailable

  @typedoc "The outcome of a final kill credited to the holder."
  @type credit :: :ignore | {:progress, t()} | {:completed, t(), pos_integer()}

  @completion_fame 1

  @doc "The Mission a character loads at login."
  @spec load(Character.t()) :: t()
  def load(%Character{} = character) do
    if lineage?(character.class),
      do: %__MODULE__{
        mob_id: character.taekwon_mission_mob_id,
        count: character.taekwon_mission_count
      },
      else: %__MODULE__{}
  end

  defp lineage?(job_id) do
    {:ok, base_mask} = JobMapid.constant("EAJ_BASEMASK")
    {:ok, taekwon} = JobMapid.constant("EAJ_TAEKWON")
    mapid = JobMapid.from_job(job_id)
    mapid >= 0 and band(mapid, base_mask) == taekwon
  end

  @doc "Whether a job may cast Taekwon Mission: TaeKwon or Baby TaeKwon, not a later class."
  @spec caster_class?(integer()) :: boolean()
  def caster_class?(job_id) do
    {:ok, second_mask} = JobMapid.constant("EAJ_UPPERMASK")
    {:ok, taekwon} = JobMapid.constant("EAJ_TAEKWON")
    mapid = JobMapid.from_job(job_id)
    mapid >= 0 and band(mapid, second_mask) == taekwon
  end

  @doc """
  Taekwon Mission's choice. A held target is kept (`:refused`) when it has
  kills, or when `roll` (0 to 99) is not 0; `roll` is not called otherwise.
  Else `draw` picks the new target, `:unavailable` when it picks none.
  """
  @spec assign(t(), (-> 0..99), (-> non_neg_integer())) :: assignment()
  def assign(%__MODULE__{mob_id: mob_id} = mission, roll, draw) do
    if mob_id != 0 and (mission.count != 0 or roll.() != 0) do
      {:refused, mission}
    else
      case draw.() do
        0 -> :unavailable
        new_id -> {:assigned, %__MODULE__{mob_id: new_id}}
      end
    end
  end

  @doc """
  Credits a final kill of `killed_mob_id`: `:ignore` unless it is the target.
  The count goes up by one, wrapping past 255. From 100 kills on `replacement`
  is called; a monster completes the Mission with its fame award, no monster
  keeps the new count.
  """
  @spec credit(t(), pos_integer(), (-> non_neg_integer())) :: credit()
  def credit(%__MODULE__{mob_id: mob_id} = mission, mob_id, replacement) when mob_id != 0 do
    count = rem(mission.count + 1, 256)

    with true <- count >= 100,
         new_id when new_id != 0 <- replacement.() do
      {:completed, %__MODULE__{mob_id: new_id}, @completion_fame}
    else
      _no_replacement -> {:progress, %{mission | count: count}}
    end
  end

  def credit(%__MODULE__{}, _killed_mob_id, _replacement), do: :ignore

  @doc """
  A stat reset's effect: a held target and its count are dropped, and the
  stored target is cleared (the stored count is left as is). Returns the
  Mission and the character columns to write.
  """
  @spec clear(t()) :: {t(), keyword()}
  def clear(%__MODULE__{mob_id: 0} = mission), do: {mission, []}
  def clear(%__MODULE__{}), do: {%__MODULE__{}, [taekwon_mission_mob_id: 0]}

  @doc "Privately sends the holder its Mission target and count; nothing for no mission."
  @spec notify(pid() | nil, t()) :: :ok
  def notify(nil, _mission), do: :ok
  def notify(_connection_pid, %__MODULE__{mob_id: 0}), do: :ok

  def notify(connection_pid, %__MODULE__{mob_id: mob_id, count: count}) do
    MessageRouter.send_to(connection_pid, %TaekwonMissionInfo{
      mob_id: mob_id,
      mob_name: display_name(mob_id),
      count: count
    })
  end

  defp display_name(mob_id) do
    case Mobs.by_id(mob_id) do
      {:ok, mob} -> mob.japanese_name || mob.name
      :error -> ""
    end
  end
end
