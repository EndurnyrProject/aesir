defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoCombofinish do
  @moduledoc """
  Raging Thrust (MO_COMBOFINISH).

  Spends one spirit sphere and usually strikes a single target. It closes the
  combo chain unless the caster can follow it up, counting the spheres left
  after this one is paid: a Monk with Asura Strike, Fury, and four spheres left,
  or a Champion with Glacier Fist and one sphere or Chain Crush Combo and two.
  Any of those opens an `:extremity` window (see `Monk.Combo`).

  A Monk link fixes the cost at 2 SP and strikes visible enemies and traps
  within two cells of the target, including the target itself, for full damage
  per strike. The follow-up window opens once for the cast.

  Renewal: 550 plus 50 per level plus STR percent for 2 plus level SP.
  Pre-renewal: 240 plus 60 per level percent for 10 plus level SP. Both modes
  spend one sphere.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 273,
    no_target_self: true,
    name: :mo_combofinish,
    # Every weapon but a bow or a two-handed staff.
    require_weapon: [
      :fist,
      :dagger,
      :one_handed_sword,
      :two_handed_sword,
      :one_handed_spear,
      :two_handed_spear,
      :one_handed_axe,
      :two_handed_axe,
      :mace,
      :two_handed_mace,
      :staff,
      :knuckle,
      :musical,
      :whip,
      :book,
      :katar,
      :revolver,
      :rifle,
      :gatling,
      :shotgun,
      :grenade,
      :huuma
    ],
    display_name: "Raging Thrust",
    ignore_status_delay: true,
    max_level: 5,
    target_type: :target_enemy,
    target_trap: true,
    no_trap_primary: true,
    damage_type: :damage,
    range: -2,
    splash_radius: 2,
    sp_cost: [renewal: [3, 4, 5, 6, 7], pre_renewal: [11, 12, 13, 14, 15]],
    sphere_cost: List.duplicate(1, 5),
    after_cast_delay: List.duplicate(1_000, 5),
    damage_splash: true

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Formulas
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgFriend
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats

  @behaviour Active

  @doc "Starts only while a Raging Quadruple Blow window is open; otherwise refused silently."
  @impl Active
  @spec begin_attempt(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, :invalid_combo}
  def begin_attempt(caster, _target, _level, _definition),
    do: with(:ok <- Combo.check(caster.combo, :thrust, now()), do: {:ok, caster})

  @impl Active
  @spec dynamic_cost(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) :: Cost.t()
  def dynamic_cost(caster, _target, level, definition),
    do: Combo.cost(caster, level, definition)

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(caster, {:unit, target_id}, level, definition) do
    now = now()

    with :ok <- attack(caster, target_id, level, definition) do
      SgFriend.trigger(caster, :thrust)
      duration = Definition.table_at_level(definition.after_cast_delay, level)
      Combo.open_follow_up(caster, :thrust, now, duration)
    end
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_combo}

  defp attack(caster, target_id, level, definition) do
    opts = skill_options(caster, level, definition)

    if SoulLink.held?({:player, caster.character_id}, :monk) do
      with {:ok, _type, {x, y, _map}} <- Combat.resolve_target_position(target_id) do
        Combat.execute_splash_attack(
          caster,
          {x, y},
          Definition.splash_radius_at_level(definition, level),
          opts ++ [target_skill_units: true, hits_ice_wall: true, shoot_range_los: true]
        )

        :ok
      end
    else
      Combat.execute_skill_attack(caster, target_id, opts)
    end
  end

  defp skill_options(caster, level, definition) do
    [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio:
        Formulas.thrust_ratio(level, PlayerStats.get_effective_stat(caster.stats, :str)),
      hit_divisions: Formulas.thrust_hit_count(),
      skip_crit: true
    ]
  end

  defp now, do: System.monotonic_time(:millisecond)
end
