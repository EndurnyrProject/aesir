defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcHelljudgement do
  @moduledoc "Hell's Judgement strikes for 100% per level and attempts Curse on every surviving hit."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 662,
    name: :npc_helljudgement,
    display_name: "Hell's Judgement",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :self,
    effect_source: :none,
    damage_type: :damage,
    damage_kind: :weapon,
    damage_splash: true,
    target_trap: true,
    splash_radius: 14,
    status: :sc_curse,
    duration2: [renewal: [18_000], pre_renewal: [30_000]]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcPulsestrike
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike

  @behaviour Active

  @impl Active
  def cast(caster, _target, level, definition),
    do: NpcPulsestrike.blast(caster, level, definition, {self(), __MODULE__, level})

  @impl Active
  def deferred({level, target}, caster),
    do:
      StatusStrike.inflict(
        Active.target_unit_ref(caster, :self),
        target,
        definition(),
        level,
        100
      )
end
