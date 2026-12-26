defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Miracle do
  @moduledoc """
  A Star Gladiator's chance to gain the celestial bonuses on a connected attack.
  The icon is shared with Spirit, but this is not a link and survives death.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_miracle,
    icon: :soullink,
    no_dispel: true,
    no_clear_buff: false,
    flags: [:no_clearance, :no_banishing_buster],
    remove_on_death: false,
    remove_on_map_change: true,
    target_types: [:player]

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Calendar
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Whether the player holds Miracle."
  @spec active?(non_neg_integer()) :: boolean()
  def active?(id), do: StatusStorage.has_status?(:player, id, :sc_miracle)

  @doc "Rolls once per counter stage, using the attacker's current map and AGI."
  @spec attempt(non_neg_integer(), (pos_integer() -> pos_integer())) :: :ok
  def attempt(id, draw) do
    with job when is_integer(job) <- UnitRegistry.player_job_id(id),
         true <- StarGladiator.lineage?(job),
         {:ok, {_, %{stats: %{progression: %{job_id: ^job}}} = player, _}} <-
           UnitRegistry.get_unit(:player, id),
         true <- Calendar.miracle_allowed?(player.map_name),
         true <- draw.(20_000) <= Config.sg_miracle_skill_ratio(),
         true <- draw.(max(1, Stats.get_effective_stat(player.stats, :agi))) <= 46 do
      Interpreter.apply_status(:player, id, :sc_miracle,
        val1: 1,
        caster_id: id,
        source_type: :player,
        duration: Config.sg_miracle_skill_duration()
      )
    end

    :ok
  end
end
