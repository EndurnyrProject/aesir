defmodule Aesir.ZoneServer.Mmo.SoulLink do
  @moduledoc """
  The Soul Linker's links: which one a player holds, the skill each comes from
  and who can hold it.

  A player holds at most one link, as the `sc_spirit` status, whose `val2` is
  the ID of the link's skill. Each class link fits one second job in all its
  versions; Spirit of Rebirth fits the High first jobs until base level 70.
  """

  import Bitwise

  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Ref

  @typedoc "A link, named after the class it strengthens."
  @type link ::
          :alchemist
          | :monk
          | :star_gladiator
          | :sage
          | :crusader
          | :super_novice
          | :knight
          | :wizard
          | :priest
          | :bard_dancer
          | :rogue
          | :assassin
          | :blacksmith
          | :hunter
          | :soul_linker
          | :rebirth

  @skill_ids %{
    alchemist: 445,
    monk: 447,
    star_gladiator: 448,
    sage: 449,
    crusader: 450,
    super_novice: 451,
    knight: 452,
    wizard: 453,
    priest: 454,
    bard_dancer: 455,
    rogue: 456,
    assassin: 457,
    blacksmith: 458,
    hunter: 460,
    soul_linker: 461,
    rebirth: 494
  }

  @links Map.new(@skill_ids, fn {link, skill_id} -> {skill_id, link} end)

  # Keeps a job's second-job class and drops its transcendent, baby, third and
  # fourth job bits.
  @second_job_mask 0xFFF

  @high_first_jobs [
    :swordman_high,
    :mage_high,
    :archer_high,
    :acolyte_high,
    :merchant_high,
    :thief_high
  ]
  @rebirth_level_limit 70

  @doc "The link a player holds, or nil. Any other unit holds none."
  @spec held(Ref.t()) :: link() | nil
  def held({:player, player_id}) do
    with %{val2: skill_id} <- StatusStorage.get_status(:player, player_id, :sc_spirit),
         {:ok, link} <- from_skill(skill_id) do
      link
    else
      _no_link -> nil
    end
  end

  def held(_unit), do: nil

  @doc "Whether the unit holds `link`."
  @spec held?(Ref.t(), link()) :: boolean()
  def held?(unit, link), do: held(unit) == link

  @doc "The ID of the skill that gives `link`."
  @spec skill_id(link()) :: pos_integer()
  def skill_id(link), do: Map.fetch!(@skill_ids, link)

  @doc "The link a skill gives, or `:error` for any other skill."
  @spec from_skill(integer()) :: {:ok, link()} | :error
  def from_skill(skill_id), do: Map.fetch(@links, skill_id)

  @doc """
  Whether a player of this job and base level can hold `link`.

  A class link fits its second job and that job's transcendent, baby, third and
  fourth versions. Spirit of Rebirth fits only the six High first jobs, below
  base level 70.
  """
  @spec fits?(link(), job_id :: integer(), base_level :: pos_integer()) :: boolean()
  def fits?(:rebirth, job_id, base_level) do
    base_level < @rebirth_level_limit and
      match?({:ok, job} when job in @high_first_jobs, AvailableJobs.job_id_to_name(job_id))
  end

  def fits?(link, job_id, _base_level) do
    band(JobMapid.from_job(job_id), @second_job_mask) == link |> class() |> JobMapid.from_job()
  end

  defp class(:bard_dancer), do: :bard
  defp class(link), do: link
end
