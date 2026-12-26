defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.Blessing do
  @moduledoc "The killing player's celestial EXP bonus, shared by every contributor."
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Calendar
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Miracle
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Ref

  @doc "Selects the first day-eligible designation, never the loot or summon owner."
  @spec rate(Ref.t() | nil, integer(), Date.t()) :: non_neg_integer()
  def rate(source, mob_id, date \\ Calendar.today())

  def rate({:player, id} = source, mob_id, date) do
    case TargetResolver.resolve(source) do
      {:ok, _pid, %PlayerState{character_id: ^id} = player, :player} ->
        influence = if Miracle.active?(id), do: :miracle, else: :normal

        case StarGladiator.blessing_slot(player.star_gladiator, mob_id, influence, date) do
          :sun -> 10 * Stats.skill_level(player.stats, 438)
          :moon -> 10 * Stats.skill_level(player.stats, 439)
          :star -> 20 * Stats.skill_level(player.stats, 440)
          nil -> 0
        end

      _ ->
        0
    end
  end

  def rate(_, _, _), do: 0
end
