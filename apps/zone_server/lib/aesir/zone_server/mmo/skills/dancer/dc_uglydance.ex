defmodule Aesir.ZoneServer.Mmo.Skills.Dancer.DcUglydance do
  @moduledoc """
  Hip Shaker (DC_UGLYDANCE). A dance draining SP from every enemy within 4 cells
  of the performer, needing a whip. A monster loses no SP to it.

  Renewal: drains 10 plus 2 per level SP, a 1 s cast plus 0.3 s fixed, a 0.3 s
  delay and a 5 s cooldown. Pre-renewal places a 30-second 7x7 enemy field
  draining 5 plus 5 per level plus level times Dancing Lesson SP every 3 s,
  with an instant cast and no cooldown. Its performer pays 1 SP every 3 s.
  Mob casts remain an immediate splash in both modes.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 325,
    name: :dc_uglydance,
    hit: :multi_hit,
    cast_cancel: [renewal: false, pre_renewal: true],
    display_name: "Hip Shaker",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    splash_radius: 4,
    duration: [renewal: [], pre_renewal: List.duplicate(30_000, 5)],
    duration2: List.duplicate(3000, 5),
    sp_cost: [23, 26, 29, 32, 35],
    cast_time: [renewal: List.duplicate(1_000, 5), pre_renewal: []],
    fixed_cast_time: [renewal: List.duplicate(300, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(300, 5), pre_renewal: []],
    cooldown: [renewal: List.duplicate(5_000, 5), pre_renewal: []],
    require_weapon: [:whip],
    damage_kind: :misc

  use Aesir.ZoneServer.Mmo.Skill.Performance

  @lesson_id 323

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Performance
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Snapshot
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Resource

  @impl Active
  def cast(%PlayerState{} = caster, :self, level, definition) do
    case GameMode.mode() do
      :renewal ->
        cast_self(caster, caster.character_id, level, definition)

      :pre_renewal ->
        Performance.perform(caster, definition, level, nil, [],
          kind: :dance,
          reach: :enemy,
          linger_ms: 0,
          upkeep: 3,
          tick: :ugly_dance,
          tick_interval: 3_000,
          no_overlap: true,
          lesson_level: Caster.lesson_level(caster, @lesson_id)
        )
    end
  end

  def cast(%MobState{} = caster, {:unit, id}, level, definition) when id == caster.instance_id,
    do: cast_self(caster, caster.instance_id, level, definition)

  defp cast_self(%{map_name: map_name, x: x, y: y} = caster, caster_id, level, definition) do
    amount = drain_amount(caster, level)

    Combat.splash_targets(map_name, {x, y}, definition.splash_radius, caster_id)
    |> Enum.each(fn {unit_type, target_id} = target ->
      OnHitEffects.direct(caster, target, BattleFlags.build(:misc, :long, true), definition.id)
      Resource.drain_sp(unit_type, target_id, amount)
    end)

    {:ok, remember(caster, level)}
  end

  defp drain_amount(caster, level) do
    case GameMode.mode() do
      :renewal -> 2 * level + 10
      :pre_renewal -> 5 + 5 * level + level * Caster.lesson_level(caster, @lesson_id)
    end
  end

  defp remember(%PlayerState{} = caster, level), do: Snapshot.remember(caster, 325, level)
  defp remember(caster, _level), do: caster
end
