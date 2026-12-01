defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjBunsinjyutsu do
  @moduledoc """
  Mirror Image (NJ_BUNSINJYUTSU) requires Nen when a player begins casting,
  not when the cast finishes. It replaces any held Mirror Image, even at a
  lower level, shows whether the new status started, and ends Nen even if
  the start is refused. A player caster's session settles every committed
  status change of the cast in its own turn, the clothes palette included.

  Both modes spend 30 to 48 SP and one Shadow Orb, with the orb spent after
  the effect. Non-player casters skip the Nen requirement and pay nothing.
  Renewal splits cast time into variable and fixed portions; pre-renewal
  uses a single variable cast time.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 532,
    name: :nj_bunsinjyutsu,
    requires: [],
    display_name: "Mirror Image",
    max_level: 10,
    target_type: :self,
    damage_type: :no_damage,
    shows_own_effect: true,
    damage_kind: :magic,
    status: :sc_bunsinjyutsu,
    sp_cost: [30, 32, 34, 36, 38, 40, 42, 44, 46, 48],
    item_cost: [%{id: 7524, amount: 1}],
    cast_time: [
      renewal: [3200, 2800, 2400, 2000, 1600, 1200, 800, 800, 800, 800],
      pre_renewal: [4000, 3500, 3000, 2500, 2000, 1500, 1000, 1000, 1000, 1000]
    ],
    fixed_cast_time: [
      renewal: [800, 700, 600, 500, 400, 300, 200, 200, 200, 200],
      pre_renewal: []
    ],
    after_cast_delay: List.duplicate(1_000, 10),
    duration: Enum.map(0..9, &(60_000 + 20_000 * &1))

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def begin_attempt(%PlayerState{character_id: id} = caster, _target, _level, _definition) do
    if StatusStorage.has_status?(:player, id, :sc_nen),
      do: {:ok, caster},
      else: {:error, :skill_failed}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def cast(caster, {:unit, caster_id}, level, definition) do
    if Caster.for(caster).id(caster) == caster_id,
      do: cast(caster, :self, level, definition),
      else: {:error, :invalid_target}
  end

  def cast(caster, :self, level, definition) do
    adapter = Caster.for(caster)
    caster_id = adapter.id(caster)
    unit_type = adapter.unit_type(caster)

    params = [
      val1: level,
      caster_id: caster_id,
      source_type: unit_type,
      duration: Definition.level_value(definition.duration, level)
    ]

    {:ok, ended} =
      StatusInterpreter.remove_status_with_events(unit_type, caster_id, :sc_bunsinjyutsu, [])

    {started?, started} =
      case StatusInterpreter.apply_status_with_events(
             unit_type,
             caster_id,
             :sc_bunsinjyutsu,
             params
           ) do
        {:ok, events} -> {true, events}
        {:error, _reason, events} -> {false, events}
      end

    {map_name, x, y} = adapter.position(caster)

    Broadcast.to_in_range(map_name, x, y, Config.view_range(), %SkillEffect{
      skill_id: definition.id,
      level: level,
      src_id: caster_id,
      target_id: caster_id,
      result: if(started?, do: 1, else: 0)
    })

    {:ok, nen} = StatusInterpreter.remove_status_with_events(unit_type, caster_id, :sc_nen, [])
    finish(caster, ended ++ started ++ nen)
  end

  defp finish(%PlayerState{} = caster, events),
    do: {:local_effects, caster, [{:player, {:status_events, events}}]}

  defp finish(caster, _events), do: {:ok, caster}
end
