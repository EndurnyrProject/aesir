defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjZenynage do
  @moduledoc """
  Throw Zeny throws coins at one enemy for misc damage.

  Both modes agree on the hit. The cast needs `500 * level` zeny when it
  begins and spends none when it ends: the throw itself pays. It rolls
  `Z + rnd(0..Z)` with `Z = 500 * level`, divides it by 3 against a boss and by
  2 against a player, then applies the target's cards and the skill rates
  without element, flee or DEF; an infinite-defense target takes 1. A player
  caster's damage is then capped at the zeny held and that amount is paid
  before the target's blockers settle, so a throw Pneuma blocks still costs
  the zeny; a target refused before the damage is calculated costs nothing.
  Siege and battleground reductions are skipped. A monster caster throws the
  same damage and pays nothing.

  The renewal range is 9 cells, the pre-renewal range 7.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 526,
    name: :nj_zenynage,
    shows_own_effect: true,
    display_name: "Throw Zeny",
    max_level: 10,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :misc,
    element: :neutral,
    ignore_element: true,
    ignore_flee: true,
    ignore_noncrit_atk_bonus: [renewal: true, pre_renewal: false],
    ignore_gvg_reduction: true,
    ignore_bg_reduction: true,
    range: [renewal: 9, pre_renewal: 7],
    sp_cost: List.duplicate(50, 10),
    zeny_cost: [500, 1_000, 1_500, 2_000, 2_500, 3_000, 3_500, 4_000, 4_500, 5_000],
    zeny_paid_by_effect: true,
    after_cast_delay: List.duplicate(5_000, 10)

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def cast(%PlayerState{zeny: zeny} = caster, {:unit, target}, level, definition) do
    opts = hit_opts(level, definition) ++ [max_damage: zeny, report_hit: true]

    case Combat.execute_misc_attack(caster, target, opts) do
      {:ok, %{calculated: paid}} -> {:ok, %{caster | zeny: zeny - paid}}
      {:error, _reason} = refused -> refused
    end
  end

  def cast(caster, {:unit, target}, level, definition) do
    with :ok <- Combat.execute_misc_attack(caster, target, hit_opts(level, definition)),
         do: {:ok, caster}
  end

  defp hit_opts(level, definition) do
    [
      skill_id: definition.id,
      skill_level: level,
      base_damage: {:target, &thrown(level, definition, &1)},
      element: :neutral
    ]
  end

  defp thrown(level, definition, %Combatant{} = target) do
    zeny = Definition.level_value(definition.zeny_cost, level)

    (zeny + DamageShared.roll(0, zeny + 1))
    |> boss_cut(target)
    |> player_cut(target)
  end

  defp boss_cut(damage, %Combatant{class: :boss}), do: div(damage, 3)
  defp boss_cut(damage, _target), do: damage

  defp player_cut(damage, %Combatant{unit_type: :player}), do: div(damage, 2)
  defp player_cut(damage, _target), do: damage
end
