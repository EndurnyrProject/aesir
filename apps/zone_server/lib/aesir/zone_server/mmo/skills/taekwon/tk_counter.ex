defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkCounter do
  @moduledoc "Counter Kick delivers one weapon hit in three equal divisions, ignoring flee."

  use Aesir.ZoneServer.Mmo.Skill,
    id: 419,
    name: :tk_counter,
    hit: :multi_hit,
    display_name: "Counter Kick",
    requires: [],
    max_level: 7,
    target_type: :target_enemy,
    no_target_self: true,
    damage_type: :damage,
    range: -2,
    element: :weapon,
    hit_count: -3,
    ignore_flee: true,
    sp_cost: [14, 12, 10, 8, 6, 4, 2]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running

  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgFriend

  @behaviour Active

  @impl Active
  def begin_attempt(caster, _target, _level, definition),
    do: TaekwonCombo.kick_attempt(caster, definition.id)

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    with :ok <-
           Combat.execute_skill_attack(caster, target,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: 190 + 30 * level,
             hit_divisions: Definition.hit_count_at_level(definition, level),
             ignore_flee: definition.ignore_flee,
             late_atk_bonus: Running.kick_atk(caster),
             skip_crit: true,
             skip_range: true
           ) do
      SgFriend.trigger(caster, :kick)
      {:ok, caster}
    end
  end
end
