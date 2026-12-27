defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcDarkcross do
  @moduledoc """
  Cross of Darkness splits 100 + 35% per level across two shadow hits.
  A surviving target risks Blind at 3% per level.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 338,
    name: :npc_darkcross,
    display_name: "Cross of Darkness",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    range: -2,
    element: :shadow,
    hit: :multi_hit,
    hit_count: -2,
    status: :sc_blind,
    duration2: [renewal: [18_000], pre_renewal: [30_000]]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, _} = target, level, definition) do
    ref = Active.target_unit_ref(caster, target)

    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100 + 35 * level,
      element: definition.element,
      hit_divisions: Definition.hit_count_at_level(definition, level),
      skip_range: true,
      skip_crit: true,
      notify_on_survive: {self(), __MODULE__, {level, ref}}
    ]

    with :ok <- Combat.execute_skill_attack(caster, ref, opts), do: {:ok, caster}
  end

  @impl Active
  def deferred({level, target}, caster) do
    StatusStrike.inflict(
      Active.target_unit_ref(caster, :self),
      target,
      definition(),
      level,
      3 * level
    )
  end
end
