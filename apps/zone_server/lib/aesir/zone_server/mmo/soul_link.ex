defmodule Aesir.ZoneServer.Mmo.SoulLink do
  @moduledoc """
  The Soul Linker's links: which one a player holds, the skill each comes from
  and who can hold it.

  A player holds at most one link, as the `sc_spirit` status, whose `val2` is
  the ID of the link's skill. Each class link fits one second job in all its
  versions; Spirit of Rebirth fits the High first jobs until base level 70.

  Under the Wizard link, a spell of the player's that a Kaite sends back does
  nothing for one Crystal Fragment (`claim_fragment/1`).
  """

  import Bitwise

  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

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
  @wizard_skill_id @skill_ids.wizard
  @crystal_fragment 7321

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

  @doc "The item ID of the Crystal Fragment."
  @spec crystal_fragment() :: pos_integer()
  def crystal_fragment, do: @crystal_fragment

  @doc """
  Spends one Crystal Fragment of a Wizard-linked player to cancel one hit a Kaite
  sent back to them. `:none` without that link, without a fragment left and for
  any other unit.

  The hit is settled in any process, so the fragment is only claimed here and the
  player's session removes it (`PlayerSession.consume_link_fragment/2`). The link
  counts its claims in `val3`, and the player's published `fragment_debits` the
  ones the published inventory already paid; the difference is not available.
  Both count under the generation of the link that made the first claim, kept in
  `val4`: a link that replaces this one goes on from its claims.
  """
  @spec claim_fragment(Ref.t()) :: :cancelled | :none
  def claim_fragment({:player, player_id} = player) do
    with %StatusEntry{val2: @wizard_skill_id} = link <-
           StatusStorage.get_status(:player, player_id, :sc_spirit),
         {:ok, {_module, state, pid}} <- UnitRegistry.get_unit(:player, player_id),
         generation = if(link.val4 == 0, do: link.generation, else: link.val4),
         paid = Stats.debited(state.stats.current_state.fragment_debits, generation),
         true <- Inventory.held_amount(state.inventory, @crystal_fragment) > link.val3 - paid do
      if claim(player_id, link, generation) do
        PlayerSession.consume_link_fragment(pid, generation)
        :cancelled
      else
        claim_fragment(player)
      end
    else
      _nothing_to_spend -> :none
    end
  end

  def claim_fragment(_unit), do: :none

  # False when another hit or another link changed the stored entry first.
  defp claim(player_id, link, generation) do
    claimed = %{link | val3: link.val3 + 1, val4: generation}
    StatusStorage.replace_status_if_current(:player, player_id, :sc_spirit, link, claimed)
  end

  defp class(:bard_dancer), do: :bard
  defp class(link), do: link
end
