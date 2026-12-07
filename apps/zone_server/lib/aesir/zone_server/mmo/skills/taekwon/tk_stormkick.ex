defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkStormkick do
  @moduledoc "Tornado Kick attacks shootable enemies and eligible skill units around the caster."

  use Aesir.ZoneServer.Mmo.Skill,
    id: 413,
    name: :tk_stormkick,
    hit: :multi_hit,
    display_name: "Tornado Kick",
    requires: [],
    max_level: 7,
    target_type: :target_enemy,
    no_target_self: true,
    target_trap: true,
    damage_type: :damage,
    damage_splash: true,
    shows_own_effect: true,
    range: -2,
    element: :weapon,
    hit_count: -3,
    splash_radius: 2,
    sp_cost: [14, 12, 10, 8, 6, 4, 2]

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running
  alias Aesir.ZoneServer.Unit.Broadcast

  @behaviour Active

  @impl Active
  def begin_attempt(caster, _target, _level, definition),
    do: TaekwonCombo.kick_attempt(caster, definition.id)

  @impl Active
  def cast(caster, target, level, definition) do
    adapter = Caster.for(caster)
    {map, x, y} = adapter.position(caster)
    {_, target_id} = Active.target_unit_ref(caster, target)

    Broadcast.to_in_range(map, x, y, Config.view_range(), %SkillEffect{
      skill_id: definition.id,
      level: level,
      src_id: adapter.id(caster),
      target_id: target_id,
      result: 1
    })

    Combat.execute_splash_attack(
      caster,
      {x, y},
      Definition.splash_radius_at_level(definition, level),
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 160 + 20 * level,
      hit_divisions: Definition.hit_count_at_level(definition, level),
      late_atk_bonus: Running.kick_atk(caster),
      skip_crit: true,
      target_skill_units: true,
      hits_ice_wall: true,
      shoot_range_los: true,
      delivery: {:splash, nil}
    )

    {:ok, caster}
  end
end
