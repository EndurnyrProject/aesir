defmodule Aesir.ZoneServer.Mmo.Skills.Rogue.RgRaid do
  @moduledoc """
  Both modes strike every enemy around the caster, then break Hiding, and roll a 10
  plus 3 per level percent 5 s stun and blind on each hit. Renewal: 50 plus 150 per
  level percent within 2 cells for 15 SP, a 20 s blind, and a 10 s mark that raises
  damage taken by 30 percent (15 on a boss). Pre-renewal: 100 plus 40 per level
  percent within 1 cell for 20 SP, a 30 s blind, and no mark.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 214,
    name: :rg_raid,
    shows_own_effect: true,
    effect_source: :caster,
    requires: [],
    display_name: "Sightless Mind",
    max_level: 5,
    duration2: [renewal: List.duplicate(20_000, 5), pre_renewal: List.duplicate(30_000, 5)],
    target_type: :self,
    target_trap: true,
    damage_type: :damage,
    splash_radius: [renewal: 2, pre_renewal: 1],
    sp_cost: [renewal: List.duplicate(15, 5), pre_renewal: List.duplicate(20, 5)],
    damage_splash: true,
    allow_when_hidden: true

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @doc "A player's cast begins only while hiding; a monster needs no hiding."
  @impl Active
  def begin_attempt(%PlayerState{character_id: caster_id} = caster, _target, _level, _def) do
    if StatusStorage.has_status?(:player, caster_id, :sc_hiding),
      do: {:ok, caster},
      else: {:error, :requires_hiding}
  end

  def begin_attempt(%MobState{} = caster, _target, _level, _definition), do: {:ok, caster}

  # A monster row names the unit the strike centres on; its position is read
  # from the spatial index, so the caster's own ref never calls its session.
  @impl Active
  def cast(caster, {:unit, target_ref}, level, definition) do
    case Combat.resolve_target_position(target_ref) do
      {:ok, _type, {x, y, map}} when map == caster.map_name ->
        Effect.show(caster, {:unit, target_ref}, level, definition)
        raid(caster, {x, y}, level, definition)

      {:ok, _type, _position} ->
        {:error, :different_map}

      {:error, _reason} = error ->
        error
    end
  end

  def cast(%{x: x, y: y} = caster, :self, level, definition) do
    Effect.show(caster, :self, level, definition)
    raid(caster, {x, y}, level, definition)
  end

  @impl Active
  def mob_cast(%MobState{} = caster, {:unit, type, id}, level, definition, _row),
    do: cast(caster, {:unit, {type, id}}, level, definition)

  defp raid(%{map_name: map_name} = caster, {x, y}, level, definition) do
    {source_type, source_id} = source = caster_ref(caster)

    map_name
    |> SplashTargets.select({x, y}, definition.splash_radius, caster_combatant(caster), false,
      target_skill_units: true,
      hits_ice_wall: true,
      shoot_range_los: true
    )
    |> Enum.each(fn target_ref ->
      # The reference never fails the cast per target: a target lost between
      # the filter and the hit is simply skipped.
      Combat.execute_skill_attack(
        caster,
        target_ref,
        attack_opts(definition, level) ++
          [notify_on_survive: {self(), __MODULE__, {source, target_ref, level}}]
      )
    end)

    StatusInterpreter.remove_status(source_type, source_id, :sc_hiding)
    {:ok, caster}
  end

  defp attack_opts(definition, level) do
    [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: skill_ratio(level),
      skip_range: true
    ]
  end

  @doc """
  Rolls Stun and Blind (and renewal's Raid) on a target a connected strike
  left alive, once its notice reaches the caster's session.
  """
  @impl Active
  def deferred({source, target_ref, level}, _caster), do: apply_riders(source, target_ref, level)

  defp caster_combatant(caster), do: caster.__struct__.to_combatant(caster)

  defp apply_riders(_source, {:skill_unit, _cell_id}, _level), do: :ok

  defp apply_riders({source_type, source_id}, {target_type, target_id}, level) do
    success_rate = 10 + 3 * level

    StatusInterpreter.apply_status(target_type, target_id, :sc_stun,
      val1: level,
      success_rate: success_rate,
      duration: 5_000,
      caster_id: source_id,
      source_type: source_type
    )

    StatusInterpreter.apply_status(target_type, target_id, :sc_blind,
      val1: level,
      success_rate: success_rate,
      duration: blind_duration(),
      caster_id: source_id,
      source_type: source_type
    )

    if GameMode.mode() == :renewal do
      StatusInterpreter.apply_status(target_type, target_id, :sc_raid,
        val1: level,
        duration: 10_000,
        success_rate: 100,
        caster_id: source_id,
        source_type: source_type
      )
    end

    :ok
  end

  defp skill_ratio(level) do
    case GameMode.mode() do
      :renewal -> 50 + 150 * level
      :pre_renewal -> 100 + 40 * level
    end
  end

  defp blind_duration, do: if(GameMode.mode() == :renewal, do: 20_000, else: 30_000)

  defp caster_ref(%PlayerState{character_id: caster_id}), do: {:player, caster_id}
  defp caster_ref(%MobState{instance_id: caster_id}), do: {:mob, caster_id}
end
