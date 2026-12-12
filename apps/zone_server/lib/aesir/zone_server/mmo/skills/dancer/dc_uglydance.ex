defmodule Aesir.ZoneServer.Mmo.Skills.Dancer.DcUglydance do
  @moduledoc """
  Hip Shaker (DC_UGLYDANCE). A dance draining SP from every enemy within 4 cells
  of the performer, needing a whip. A monster loses no SP to it.

  Renewal: drains 10 plus 2 per level SP, a 1 s cast plus 0.3 s fixed, a 0.3 s
  delay and a 5 s cooldown. Pre-renewal places a 30-second 7x7 enemy field
  draining 5 plus 5 per level plus level times Dancing Lesson SP every 3 s,
  with an instant cast and no cooldown. Its performer pays 1 SP every 3 s.
  A player's renewal cast shows its effect on the performer before draining.
  A monster's renewal cast does nothing; a classic monster performs the field
  like a player, with no lesson bonus and no SP paid.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 325,
    name: :dc_uglydance,
    shows_own_effect: true,
    effect_source: [renewal: :caster, pre_renewal: :none],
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
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Performance
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Snapshot
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Resource

  @impl Active
  def cast(%PlayerState{} = caster, :self, level, definition) do
    case GameMode.mode() do
      :renewal -> cast_self(caster, level, definition)
      :pre_renewal -> perform(caster, level, definition)
    end
  end

  def cast(%MobState{} = caster, {:unit, id}, level, definition) when id == caster.instance_id do
    case GameMode.mode() do
      :renewal -> {:ok, caster}
      :pre_renewal -> perform(caster, level, definition)
    end
  end

  defp perform(caster, level, definition) do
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

  defp cast_self(%{map_name: map_name, x: x, y: y} = caster, level, definition) do
    :ok = Effect.show(caster, :self, level, definition)
    amount = 2 * level + 10

    Combat.splash_targets(map_name, {x, y}, definition.splash_radius, caster.character_id)
    |> Enum.each(fn {unit_type, target_id} = target ->
      OnHitEffects.direct(caster, target, BattleFlags.build(:misc, :long, true), definition.id)
      Resource.drain_sp(unit_type, target_id, amount)
    end)

    {:ok, Snapshot.remember(caster, 325, level)}
  end
end
