defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.Anger do
  @moduledoc "Resolves the hated class before applying the learned weapon bonus."
  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Miracle

  @doc "The percentage for this target, before rounding each weapon component."
  @spec rate(Combatant.t(), Combatant.t()) :: non_neg_integer()
  def rate(%Combatant{unit_type: :player, anger: {choices, levels}} = player, target) do
    influence = if Miracle.active?(player.unit_id), do: :miracle, else: :normal
    slot = StarGladiator.anger_slot(choices, class_id(target), influence)

    case Map.get(levels, slot, 0) do
      0 -> 0
      level -> bonus(player, slot, level)
    end
  end

  def rate(_, _), do: 0

  defp class_id(%{unit_type: :player, progression: %{job_id: id}}), do: id
  defp class_id(%{unit_type: :mob, monster_id: id}), do: id || -1
  defp class_id(%{unit_type: :homunculus, homunculus_class_id: id}), do: id || -1
  defp class_id(_), do: -1

  defp bonus(player, slot, level) do
    str = if slot == :star, do: DamageInputs.effective_stat(player, :str), else: 0

    sum =
      player.progression.base_level + DamageInputs.effective_stat(player, :dex) +
        DamageInputs.effective_luk(player) + str

    rate = if level < 4, do: div(sum, 12 - 3 * level), else: sum
    if GameMode.mode() == :renewal, do: min(rate, 25 * level), else: rate
  end
end
