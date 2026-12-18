defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoInvestigate do
  @moduledoc """
  Occult Impaction (MO_INVESTIGATE).

  A single-target physical strike, usable against any enemy in range. It deals
  bonus damage when the target is the Monk's own linked Root peer, closing the
  pair after the hit lands.

  The strike always connects: a high-flee or perfect-dodge target cannot evade
  it.

  Renewal: 100 per level percent, plus half again against a rooted target, the
  weapon element followed by a forced neutral attribute step, a 0.5 s cast plus
  0.5 s fixed. Pre-renewal: 100 plus 75 per level percent with no Root bonus,
  neutral element, and a 1 s cast. Both ignore flee and pierce DEF without
  equipment. Renewal adds half the target's hard DEF scaled by the skill
  ratio; pre-renewal scales damage by twice the target's combined DEF.
  """

  @sp_costs Enum.map(1..5, &Aesir.ZoneServer.Mmo.Skills.Monk.Formulas.occult_sp_cost/1)
  @timing Aesir.ZoneServer.Mmo.Skills.Monk.Formulas.occult_timing()

  use Aesir.ZoneServer.Mmo.Skill,
    id: 266,
    name: :mo_investigate,
    masteries: :none,
    def_piercing: :innate,
    forced_neutral: [renewal: true, pre_renewal: false],
    cast_cancel: false,
    # Player-coupled at runtime (character_id), but accepted by the previous mob gate.
    # Kept mob-selectable with [] to preserve exact pre-migration behaviour; a mob caster
    # falls through to the {:error, :invalid_target} clause as it does today.
    requires: [],
    display_name: "Occult Impaction",
    max_level: 5,
    target_type: :target_enemy,
    target_trap: true,
    damage_type: :damage,
    ignore_flee: true,
    range: 2,
    sp_cost: @sp_costs,
    sphere_cost: List.duplicate(1, 5),
    cast_time: [
      renewal: List.duplicate(@timing.cast_time, 5),
      pre_renewal: List.duplicate(1_000, 5)
    ],
    fixed_cast_time: [renewal: List.duplicate(@timing.fixed_cast_time, 5), pre_renewal: []],
    after_cast_delay: List.duplicate(@timing.after_cast_delay, 5)

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Formulas
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Root
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, {:unit, target_id}, level, definition) do
    with {:ok, target_type, _position} <- Combat.resolve_target_position(target_id) do
      attack(caster, caster_id, target_id, level, definition, target_type)
    end
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  defp attack(caster, caster_id, target_id, level, definition, target_type) do
    with :ok <- Root.check_cast(:player, caster_id, definition.id),
         opts <- attack_opts(caster, definition, level, target_type, target_id),
         :ok <- Combat.execute_skill_attack(caster, target_id, opts) do
      if Root.rooted?(:player, caster_id), do: Root.close(:player, caster_id)
      {:ok, caster}
    end
  end

  defp attack_opts(caster, definition, level, target_type, target_id) do
    element_opts() ++
      [
        skill_id: definition.id,
        skill_level: level,
        skill_ratio: Formulas.occult_ratio(level, Root.rooted?(target_type, target_id)),
        skip_crit: true,
        skip_range: true,
        ignore_flee: true,
        spirit_spheres: 1 + SpiritSpheres.count(caster.spirit_spheres)
      ]
  end

  defp element_opts do
    case GameMode.mode() do
      :renewal -> []
      :pre_renewal -> [element: :neutral]
    end
  end
end
