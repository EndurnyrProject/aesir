defmodule Aesir.ZoneServer.Mmo.Skills.Bard.BaFrostjoker do
  @moduledoc """
  Frost Joker (BA_FROSTJOKER). A joke that may freeze everyone on screen, the
  caster's party included, for 12 to 20 SP.

  Renewal: a 0.3 s delay, a 5 s cooldown, and a 27 s freeze on enemies.
  Pre-renewal: a 4 s delay, no cooldown, and a 12 s freeze on enemies. Party
  members freeze for 15 s in both modes.
  """

  import Bitwise

  use Aesir.ZoneServer.Mmo.Skill,
    id: 318,
    name: :ba_frostjoker,
    shows_own_effect: true,
    requires: [],
    display_name: "Frost Joker",
    max_level: 5,
    duration2: [renewal: List.duplicate(27_000, 5), pre_renewal: List.duplicate(12_000, 5)],
    target_type: :self,
    damage_type: :no_damage,
    range: 0,
    sp_cost: [12, 14, 16, 18, 20],
    cast_time: List.duplicate(0, 5),
    fixed_cast_time: List.duplicate(0, 5),
    after_cast_delay: [renewal: List.duplicate(300, 5), pre_renewal: List.duplicate(4_000, 5)],
    cooldown: [renewal: List.duplicate(5_000, 5), pre_renewal: []],
    damage_splash: true,
    damage_kind: :misc

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @skill_id 318

  @delay_ms 3_000
  @invisible_option Option.id(:invisible)
  @mado_option Option.id(:madogear)

  @impl Active
  def cast(caster, target, level, definition) do
    cast(caster, target, level, definition, &Skill.defer/3)
  end

  @doc false
  @spec cast(Active.caster(), Active.target(), pos_integer(), struct(), function()) ::
          {:ok, Active.caster()}
  def cast(caster, _target, level, definition, scheduler) do
    :ok = Effect.show(caster, :self, level, definition)
    {caster_type, caster_id} = caster_ref(caster)

    payload = %{
      map_name: caster.map_name,
      x: caster.x,
      y: caster.y,
      caster_type: caster_type,
      caster_id: caster_id,
      deferred_epoch: caster.deferred_epoch,
      skill_level: level
    }

    _timer = scheduler.(__MODULE__, payload, @delay_ms)
    {:ok, caster}
  end

  @doc "Resolves a scheduled Frost Joker event from the caster's live session state."
  @impl Active
  def deferred(payload, caster) do
    if current_event?(payload, caster) do
      resolve_candidates(payload, caster)
    end

    :ok
  end

  defp current_event?(
         %{
           map_name: map_name,
           caster_type: caster_type,
           caster_id: caster_id,
           deferred_epoch: epoch
         },
         %{map_name: map_name, deferred_epoch: epoch} = caster
       ) do
    caster_ref(caster) == {caster_type, caster_id} and Unit.living?(caster) and
      match?(
        {:ok, {_current_x, _current_y, ^map_name}},
        SpatialIndex.get_unit_position(caster_type, caster_id)
      )
  end

  defp current_event?(_payload, _caster), do: false

  defp resolve_candidates(
         %{map_name: map_name, x: x, y: y, skill_level: level} = payload,
         caster
       ) do
    area_size = Config.frost_joker_area_size()

    map_name
    |> SpatialIndex.get_all_units_in_range(x, y, area_size)
    |> Enum.filter(&(elem(&1, 0) in [:player, :mob, :homunculus]))
    |> Enum.each(&apply_freeze(&1, payload, caster, level))
  end

  defp apply_freeze({unit_type, unit_id}, payload, caster, level) do
    unless {unit_type, unit_id} == {payload.caster_type, payload.caster_id} do
      with {:ok, _pid, target, ^unit_type} <- TargetResolver.resolve(unit_type, unit_id),
           false <- excluded_player?(target),
           false <- Targeting.permission_refused?(caster, {unit_type, unit_id}),
           {:ok, success_rate, duration} <- eligibility(caster, target, level) do
        OnHitEffects.direct(caster, {unit_type, unit_id}, BattleFlags.type_bit(:misc), @skill_id)

        _ =
          StatusInterpreter.apply_status(unit_type, unit_id, :sc_freeze,
            duration: duration,
            success_rate: success_rate,
            caster_id: payload.caster_id,
            source_type: payload.caster_type
          )
      end
    end
  end

  defp excluded_player?(%PlayerState{option: option} = target) do
    (option &&& (@invisible_option ||| @mado_option)) != 0 or Invincibility.active?(target)
  end

  defp excluded_player?(_target), do: false

  defp eligibility(
         %PlayerState{party_id: party_id},
         %PlayerState{party_id: party_id} = target,
         level
       )
       when party_id > 0 do
    if Unit.living?(target) do
      {:ok, party_chance(level), 15_000}
    else
      {:error, :target_dead}
    end
  end

  defp eligibility(%PlayerState{} = caster, %HomunculusState{} = target, level) do
    owner = UnitRegistry.get_unit(:player, target.owner_character_id)

    party? =
      target.owner_character_id == caster.character_id or
        (caster.party_id > 0 and
           match?({:ok, {_, %{party_id: party_id}, _}} when party_id == caster.party_id, owner))

    cond do
      not Unit.living?(target) -> {:error, :target_dead}
      party? -> {:ok, party_chance(level), 15_000}
      true -> enemy_eligibility(caster, target, level)
    end
  end

  defp eligibility(caster, target, level), do: enemy_eligibility(caster, target, level)

  defp enemy_eligibility(caster, target, level) do
    case Targeting.validate_enemy(caster, target) do
      :ok -> {:ok, enemy_chance(level), enemy_freeze_duration()}
      {:error, reason} -> {:error, reason}
    end
  end

  defp enemy_freeze_duration do
    case GameMode.mode() do
      :renewal -> 27_000
      :pre_renewal -> 12_000
    end
  end

  defp enemy_chance(level), do: 15 + 5 * level
  defp party_chance(level), do: div(enemy_chance(level) * 10, 4) / 10

  defp caster_ref(%PlayerState{character_id: caster_id}), do: {:player, caster_id}
  defp caster_ref(%MobState{instance_id: caster_id}), do: {:mob, caster_id}
end
