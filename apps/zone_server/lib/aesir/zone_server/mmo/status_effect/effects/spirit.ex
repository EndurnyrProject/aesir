defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Spirit do
  @moduledoc """
  A Soul Linker's link on a player, the same in both modes except that renewal's
  four Soul Reaper souls keep it from starting.

  `val1` is the link's level and `val2` the ID of its skill, which tells the
  links apart (`Mmo.SoulLink`): a player holds one link at a time, and what a
  class link does is decided by the skill or rule it strengthens. It starts only
  on a player whose class fits it, checked before the held link is considered: a
  wrong class is refused even while a stronger link is held, while a weaker link
  that fits succeeds and changes nothing.

  Spirit of Rebirth raises each base stat below `base level - 10`, at most 50, up
  to that value. The amounts are fixed when the link starts, from the player's
  own stats: equipment, job bonuses, passive skills and foods count, every other
  status does not. Blessing and Increase AGI end it.

  `val3` and `val4` count the Crystal Fragments claimed under a Wizard link
  (`Mmo.SoulLink.claim_fragment/1`). A link that replaces another takes them over,
  since the holder's session may not have removed those fragments yet.

  A link ends on logout, on death, on a job change and with every clearing of
  buffs.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_spirit,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    flags: [:no_clearance, :no_banishing_buster],
    properties: [:buff],
    calc_flags: [:all],
    no_save: true,
    target_types: [:player],
    prevented_by: [
      renewal: [:sc_soulgolem, :sc_soulshadow, :sc_soulfalcon, :sc_soulfairy],
      pre_renewal: []
    ],
    icon: :soullink,
    opt3: :soullink

  import Aesir.ZoneServer.Mmo.StatusEffect.Helpers, only: [put_state: 3]

  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @primary_stats [:str, :agi, :vit, :int, :dex, :luk]
  @rebirth_stat_cap 50

  @impl true
  def before_overlap({:player, player_id}, %{val2: skill_id}, _context) do
    with {:ok, link} <- SoulLink.from_skill(skill_id),
         {:ok, {_module, %PlayerState{stats: %{progression: progression}}, _pid}} <-
           UnitRegistry.get_unit(:player, player_id),
         true <- SoulLink.fits?(link, progression.job_id, progression.base_level) do
      :continue
    else
      _unfit -> {:refuse, :wrong_class}
    end
  end

  @impl true
  def overlap(_target, held, incoming) do
    with :replace <- Definition.level_overlap(metadata(), held, incoming),
         do: {:replace, %{incoming | val3: held.val3, val4: held.val4}}
  end

  @impl true
  def on_apply({:player, player_id}, %{val2: skill_id} = instance, _context) do
    with {:ok, :rebirth} <- SoulLink.from_skill(skill_id),
         {:ok, {_module, %PlayerState{stats: stats}, _pid}} <-
           UnitRegistry.get_unit(:player, player_id) do
      {:ok, put_state(instance, :gains, rebirth_gains(stats))}
    else
      {:ok, _other_link} -> {:ok, instance}
      {:error, :not_found} -> {:error, :target_not_found}
    end
  end

  @impl true
  def modifiers(%{state: %{gains: gains}}, _context), do: gains
  def modifiers(_instance, _context), do: %{}

  defp rebirth_gains(stats) do
    raised_to = min(stats.progression.base_level - 10, @rebirth_stat_cap)

    Map.new(@primary_stats, &{&1, max(raised_to - Stats.get_own_stat(stats, &1), 0)})
  end
end
