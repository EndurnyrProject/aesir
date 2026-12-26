defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgHate do
  @moduledoc "Hatred remembers an enemy's class, not the particular unit targeted."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 434,
    name: :sg_hate,
    display_name: "Hatred of the Sun Moon and Stars",
    max_level: 3,
    target_type: :target_enemy,
    damage_kind: :magic,
    damage_type: :no_damage,
    effect_source: :none,
    range: 9,
    sp_cost: [100, 100, 100],
    cast_time: [renewal: [], pre_renewal: [1000, 1000, 1000]],
    fixed_cast_time: [renewal: [3000, 3000, 3000], pre_renewal: []]

  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def cast(player, {:unit, ref} = target, level, definition) do
    with {:ok, _, %module{} = live, type} when type != :skill_unit <- TargetResolver.resolve(ref),
         :ok <- Targeting.validate_enemy(player, live) do
      Effect.show(player, target, level, definition)

      facts = %{
        class_id: class_id(live),
        size: module.get_size(live),
        max_hp: module.get_stats(live).max_hp
      }

      designate(player, StarGladiator.slot(level), facts)
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_target}
    end
  end

  defp class_id(%PlayerState{stats: stats}), do: stats.progression.job_id
  defp class_id(%MobState{mob_id: id}), do: id
  defp class_id(%HomunculusState{class_id: id}), do: id

  defp designate(player, slot, facts) do
    with {:ok, choices} <- StarGladiator.hate(player.star_gladiator, slot, facts),
         {:ok, saved} <- StarGladiator.save(player, choices) do
      {:ok, %{saved | pending_star_gladiator_info: {:saved, slot, facts.class_id}}}
    else
      {:error, :occupied} ->
        id = StarGladiator.hatred(player.star_gladiator, slot)

        {:failed, %{player | pending_star_gladiator_info: {:existing, slot, id}}, :failed,
         :after_effect}

      {:error, _} ->
        {:failed, player, :failed, :after_effect}
    end
  end
end
