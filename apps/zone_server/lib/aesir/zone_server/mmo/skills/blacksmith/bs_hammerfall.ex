defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsHammerfall do
  @moduledoc """
  Hammer Fall (BS_HAMMERFALL). One second after the cast, tries to stun every enemy
  in a 5x5 area around the targeted cell with a 20 plus 10 per level percent chance,
  dealing no damage, for 10 SP with a bladed or blunt weapon.

  Renewal stuns for 4.5 s; pre-renewal for 5 s.
  """

  # Requirement gap closed: this player-only cast crashes when invoked by a mob.
  use Aesir.ZoneServer.Mmo.Skill,
    id: 110,
    name: :bs_hammerfall,
    requires: [:player_state],
    display_name: "Hammer Fall",
    max_level: 5,
    target_type: :ground,
    shows_own_effect: true,
    damage_type: :no_damage,
    range: 1,
    splash_radius: 2,
    sp_cost: List.duplicate(10, 5),
    duration: [renewal: List.duplicate(4_500, 5), pre_renewal: List.duplicate(5_000, 5)],
    duration2: [renewal: List.duplicate(4500, 5), pre_renewal: List.duplicate(5000, 5)],
    require_weapon: [:dagger, :one_handed_sword, :one_handed_axe, :two_handed_axe, :mace],
    damage_splash: true

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastEnd
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @delay_ms 1_000

  @typedoc """
  The ground impact captured when Hammer Fall is cast: the caster, the cell and
  level, and the enemies standing in the area then (the reference arms one
  stun timer per target it found at cast end, keeping that target's id).
  """
  @type impact :: %{
          caster_id: pos_integer(),
          map_name: String.t(),
          center: {integer(), integer()},
          level: pos_integer(),
          targets: [Ref.t()]
        }

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()}
  def cast(
        %{character_id: caster_id, map_name: map_name} = caster,
        {:ground, x, y},
        level,
        _definition
      ) do
    # The reference's ground cast end re-enters its no-damage cast end for every
    # enemy in the area at once: each target's cast-end tail runs then, and its
    # own one-second stun timer is armed from there with that target's id.
    targets = Combat.splash_targets(map_name, {x, y}, definition().splash_radius, caster_id)
    Enum.each(targets, &perform_castend_tail(caster, &1))

    payload = %{
      caster_id: caster_id,
      map_name: map_name,
      center: {x, y},
      level: level,
      targets: targets
    }

    Skill.defer(__MODULE__, payload, @delay_ms)
    {:ok, caster}
  end

  @doc """
  Attempts Hammer Fall's delayed stun on the enemies the cast captured.

  The reference's timer keeps each target's id and stuns it only while that
  target and the caster are still alive and on the same map; a target that left
  the area keeps its stun and one that entered after the cast never gets one.
  """
  @impl Active
  @spec deferred(impact(), PlayerState.t() | nil) :: :ok
  def deferred(%{caster_id: caster_id, level: level, targets: targets} = impact, caster) do
    map_name = caster_map(caster, impact)

    Enum.each(targets, fn target_ref ->
      if caster_alive?(caster) and present?(target_ref, map_name),
        do: stun(target_ref, level, caster_id)
    end)
  end

  defp caster_map(%PlayerState{map_name: map_name}, _impact), do: map_name
  defp caster_map(_caster, %{map_name: map_name}), do: map_name

  defp caster_alive?(%PlayerState{} = caster), do: Unit.living?(caster)
  defp caster_alive?(_caster), do: true

  # The recorded target, still registered and alive on the caster's map.
  defp present?({unit_type, target_id}, map_name) do
    case UnitRegistry.get_unit(unit_type, target_id) do
      {:ok, {_module, state, _pid}} ->
        Unit.living?(state) and Map.get(state, :map_name) == map_name

      {:error, _reason} ->
        false
    end
  end

  # The cast-end tail of one target, as the reference's per-target re-entry
  # makes it: the monster's skill-used event and, for the player caster, the
  # on-skill procs for that target too.
  defp perform_castend_tail(%PlayerState{} = caster, target_ref),
    do: CastEnd.complete_target(caster, definition().id, {:unit, target_ref}, on_skill: true)

  defp perform_castend_tail(_no_player_caster, _target_ref), do: :ok

  # Every enemy the area held is stunned, whatever its type: the reference's
  # re-entry checks players, monsters, homunculi, mercenaries and elementals.
  # Its timer applies the status to the recorded target, so an enemy player on
  # a PvP map is stunned too.
  defp stun({unit_type, target_id}, level, caster_id) do
    StatusInterpreter.apply_status(unit_type, target_id, :sc_stun,
      caster_id: caster_id,
      val1: level,
      duration: Enum.at(definition().duration, level - 1),
      success_rate: 20 + level * 10
    )
  end
end
