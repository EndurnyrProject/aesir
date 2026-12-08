defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Ruwach do
  @moduledoc """
  Ruwach (SC_RUWACH).

  A 10-second self aura backing AL_RUWACH. It re-centers on the caster every
  500ms tick (rAthena's native 20ms is coarsened to 500ms here): each pulse
  reveals concealed units (`:sc_hiding`/`:sc_cloaking`) within radius 2 of the
  caster's current cell and deals a single holy magic hit to each unit it
  revealed that is the caster's enemy (combat bans and attack immunity
  included). A pulse ends a unit's concealments in order and owns the reveal
  only when it ends the last one it found itself, so overlapping pulses strike
  a unit once even when they split its concealments between them.
  A unit that was not concealed is never hit, and an immune unit is revealed
  but not hit. The first pulse fires on apply. The caster is never
  revealed or hit. If the caster's position cannot be resolved (logged
  out/dead) the pulse is a safe no-op and the status expires normally. It is
  kept across a logout; the restore does not pulse and resumes at the next tick.

  rAthena (`skill_db` id 24): `SplashArea: 2`, `Element: Holy`, `Duration1: 10000`,
  status option `Ruwach`; the holy hit's skill ratio is `base (100) + 45`
  (`src/map/skills/acolyte/ruwach.cpp`).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_ruwach,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    duration: 10_000,
    tick_interval: 500,
    option: :ruwach

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @skill_id 24
  @skill_level 1
  @radius 2
  @skill_ratio 145
  @hidden_statuses [:sc_hiding, :sc_cloaking]

  @impl true
  def on_apply(_target, instance, %{loaded: true}), do: {:ok, instance}

  def on_apply({unit_type, _unit_id}, instance, %{target_id: caster_id}) do
    pulse(unit_type, caster_id)
    {:ok, instance}
  end

  @impl true
  def on_tick({unit_type, _unit_id}, instance, %{target_id: caster_id}) do
    pulse(unit_type, caster_id)
    {:ok, instance}
  end

  @spec pulse(atom(), integer()) :: :ok
  defp pulse(unit_type, caster_id) do
    case SpatialIndex.get_unit_position(unit_type, caster_id) do
      {:ok, {x, y, map_name}} ->
        revealed = reveal_concealed(map_name, x, y, {unit_type, caster_id})
        strike_revealed(map_name, x, y, caster_id, revealed)

      {:error, :not_found} ->
        :ok
    end
  end

  @spec reveal_concealed(String.t(), integer(), integer(), {atom(), integer()}) :: [
          {atom(), integer()}
        ]
  defp reveal_concealed(map_name, x, y, caster) do
    map_name
    |> SpatialIndex.get_all_units_in_range(x, y, @radius)
    |> Enum.filter(fn target -> CombatTarget.combat_unit?(target) and living?(target) end)
    |> Enum.reject(&(&1 == caster))
    |> Enum.filter(&revealed?/1)
  end

  @spec strike_revealed(String.t(), integer(), integer(), integer(), [{atom(), integer()}]) ::
          :ok
  defp strike_revealed(_map_name, _x, _y, _caster_id, []), do: :ok

  defp strike_revealed(map_name, x, y, caster_id, revealed) do
    case Combat.resolve_combatant(caster_id) do
      {:ok, caster} ->
        map_name
        |> Combat.splash_targets({x, y}, @radius, caster_id)
        |> Enum.filter(&(&1 in revealed))
        |> Enum.each(fn {unit_type, target_id} ->
          Combat.apply_skill_unit_damage(
            caster,
            unit_type,
            target_id,
            @skill_id,
            @skill_level,
            :holy,
            @skill_ratio,
            delivery: :direct
          )
        end)

      {:error, _reason} ->
        :ok
    end
  end

  # The last concealment found is ended last and decides ownership: a pulse
  # that reads after another ended it finds nothing left to claim.
  defp revealed?({unit_type, unit_id} = target) do
    held =
      @hidden_statuses
      |> Enum.map(&{&1, StatusStorage.get_status(unit_type, unit_id, &1)})
      |> Enum.reject(&match?({_status_id, nil}, &1))

    case Enum.split(held, -1) do
      {_others, []} ->
        false

      {others, [{owner_id, owner_entry}]} ->
        Enum.each(others, fn {status_id, entry} -> end_concealment(target, status_id, entry) end)
        end_concealment(target, owner_id, owner_entry)
    end
  end

  # True only when this call removed the held entry; a lost compare-delete
  # reads again, so an entry another pulse already ended answers false.
  defp end_concealment(_target, _status_id, nil), do: false

  defp end_concealment({unit_type, unit_id} = target, status_id, held) do
    Interpreter.remove_status_if_current(unit_type, unit_id, status_id, held) or
      end_concealment(target, status_id, StatusStorage.get_status(unit_type, unit_id, status_id))
  end

  defp living?({unit_type, unit_id}) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, state, _pid}} -> Unit.living?(state)
      {:error, :not_found} -> false
    end
  end
end
