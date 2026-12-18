defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjIssen do
  @moduledoc """
  Final Strike spends the caster's vitality on a neutral strike that cannot miss or crit.
  In renewal the caster slides through its target, strikes with a weapon-powered misc hit
  boosted by its remaining Mirror Images, then sets its HP to 1% of maximum (at least 1).
  In pre-renewal it strikes with STR and current HP, sets HP to 1, then slides.
  A refused slide never cancels the hit; a lost hit never spares the HP, Nen or Hiding.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 544,
    name: :nj_issen,
    hit: [renewal: :multi_hit, pre_renewal: :single],
    display_name: "Final Strike",
    requires: [],
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: [renewal: :misc, pre_renewal: :weapon],
    range: 5,
    element: :neutral,
    ignore_flee: true,
    ignore_noncrit_atk_bonus: [renewal: true, pre_renewal: false],
    sp_cost: [55, 60, 65, 70, 75, 80, 85, 90, 95, 100],
    after_cast_delay: [renewal: List.duplicate(3000, 10), pre_renewal: []]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Combat.EquipDrain
  alias Aesir.ZoneServer.Mmo.Combat.SkillRange
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.WeaponHand

  @behaviour Active

  @impl Active
  def begin_attempt(%PlayerState{} = caster, _target, _level, _definition) do
    cond do
      GameMode.mode() == :pre_renewal and caster.stats.current_state.hp < 2 ->
        {:error, :skill_failed}

      StatusStorage.has_status?(:player, caster.character_id, :sc_nen) ->
        {:ok, caster}

      true ->
        {:error, :skill_failed}
    end
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def mob_cast(caster, {:unit, type, id}, level, definition, _row),
    do: cast(caster, {:unit, {type, id}}, level, definition)

  @impl Active
  def cast(caster, {:unit, target}, level, _definition) do
    map = caster.map_name

    case TargetResolver.resolve_target_position(target) do
      {:ok, type, {x, y, ^map}} ->
        {dx, dy} = Geometry.sector_step(x - caster.x, y - caster.y)
        landing = {x + 2 * dx, y + 2 * dy}
        ref = if is_integer(target), do: {type, target}, else: target
        sequence(GameMode.mode(), caster, ref, level, landing)

      {:ok, _, _} ->
        {:error, :different_map}

      {:error, _} = error ->
        error
    end
  end

  defp sequence(:renewal, caster, target, level, landing) do
    payload = {:strike, target, level}
    slide(caster, landing, [{:call, __MODULE__, payload}])
  end

  defp sequence(:pre_renewal, caster, target, level, landing) do
    attacker = caster.__struct__.to_combatant(caster)

    base =
      40 * DamageInputs.effective_stat(attacker, :str) + div(current_hp(caster) * 8 * level, 100)

    caster =
      strike(caster, fn ->
        Combat.execute_skill_attack(caster, target,
          skill_id: 544,
          skill_level: level,
          base_damage: base,
          element: :neutral,
          ignore_flee: true,
          skip_crit: true,
          skip_range: true,
          ignore_size: true,
          refine_atk: refine_atk(caster)
        )
      end)

    slide(finish(caster, attacker, 1), landing, [])
  end

  defp refine_atk(%PlayerState{stats: %Stats{right_hand: %WeaponHand{refine_atk: refine}}}),
    do: refine

  defp refine_atk(_caster), do: 0

  defp slide(caster, {x, y}, steps) do
    case ForcedMovement.plan(caster, x, y, path: :easy, gate: :siege) do
      {:ok, plan} -> land(caster, plan, steps)
      {:error, reason} -> after_slide(ForcedMovement.refused(caster, reason), steps)
    end
  end

  defp land(%PlayerState{} = caster, plan, steps),
    do:
      {:ok,
       PlayerState.put_pending_forced_movement(caster, %{
         plan
         | then: steps,
           run_steps_after_warp: steps != []
       })}

  defp land(%MobState{} = caster, plan, steps) do
    {:noreply, moved} =
      MovementHandler.handle_relocation(
        caster,
        caster.x,
        caster.y,
        caster.map_name,
        plan.x,
        plan.y
      )

    after_slide(moved, steps)
  end

  defp after_slide(caster, []), do: {:ok, caster}

  defp after_slide(caster, [{:call, __MODULE__, payload}]),
    do: movement_step(payload, caster, %{})

  @impl Active
  def movement_step({:strike, target, level}, caster, _context) do
    attacker = caster.__struct__.to_combatant(caster)
    hp = current_hp(caster)
    shadows = shadows(attacker)

    caster =
      strike(caster, fn ->
        Combat.execute_misc_attack(caster, target,
          skill_id: 544,
          skill_level: level,
          element: :neutral,
          weapon_flag: true,
          same_map: true,
          hit_divisions: if(shadows > 0, do: -(shadows + 2), else: 1),
          base_damage: {:target, &base(attacker, hp, level, shadows, &1)}
        )
      end)

    {:ok, finish(caster, attacker, max(div(attacker.max_hp, 100), 1))}
  end

  defp base(attacker, hp, level, shadows, target) do
    opts = [
      skill_id: 544,
      skill_level: level,
      element: :neutral,
      ranged: SkillRange.classify(attacker, target, 544, level) == :long
    ]

    {:ok, %{damage: atk}} =
      DamageCalculator.calculate_damage_ignoring_target_cards(attacker, target, opts)

    base = hp + div(atk * hp * level, attacker.max_hp)
    bonus = if shadows > 0, do: div(base * 2 * (shadows + 1), 10), else: 0
    {hard, soft} = DamageInputs.status_defense(target)
    <<defense::signed-16>> = <<hard + soft::16>>
    base + bonus - defense
  end

  defp shadows(attacker) do
    case StatusStorage.get_status(attacker.unit_type, attacker.unit_id, :sc_bunsinjyutsu) do
      %{val2: charges} when charges > 0 -> charges
      _ -> 0
    end
  end

  defp current_hp(%PlayerState{stats: stats}), do: stats.current_state.hp
  defp current_hp(%MobState{hp: hp}), do: hp

  # The strike's recovery precedes the HP reset, including after a slide.
  defp strike(caster, attack) do
    {_result, drains} = EquipDrain.collect(caster, attack)
    EquipDrain.settle(caster, drains)
  end

  defp finish(caster, attacker, hp) do
    caster = Caster.set_hp(caster, hp)
    StatusInterpreter.remove_status(attacker.unit_type, attacker.unit_id, :sc_nen)
    StatusInterpreter.remove_status(attacker.unit_type, attacker.unit_id, :sc_hiding)
    caster
  end
end
