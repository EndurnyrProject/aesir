defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcGranddarkness do
  @moduledoc """
  Grand Cross of Darkness places a shadow cross on the caster. Each cell has
  three charges and attempts Blind on every connecting hit, including players.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 339,
    name: :npc_granddarkness,
    display_name: "Grand Cross of Darkness",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :self,
    effect_source: :none,
    damage_type: :damage,
    damage_kind: :magic,
    element: :shadow,
    ignore_atk_card: true,
    ignore_flee: true,
    self_hit_weapon: true,
    def_piercing: :never,
    dummy_unit: true,
    after_cast_walk_delay: [1_000],
    hit_interval: 300,
    unit_duration: [950],
    status: :sc_blind,
    duration2: [renewal: [18_000], pre_renewal: [30_000]]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrGrandcross
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike

  @behaviour Active
  @behaviour Ground

  @impl Active
  def cast(caster, _target, level, definition),
    do: CrGrandcross.place(caster, definition.name, level)

  @impl Ground
  def on_place(group), do: CrGrandcross.placement(group, definition(), hits_caster: true)

  @impl Ground
  defdelegate unit_targets(group, cell, refs), to: CrGrandcross

  @impl Ground
  def on_interval(group, _now), do: {:ok, group}

  @impl Ground
  def on_unit_hit(group, cell, target, _now) do
    CrGrandcross.strike(group, cell, target, definition(), &blind/4)
  end

  defp blind(source, type, id, level) do
    StatusStrike.inflict({source.unit_type, source.unit_id}, {type, id}, definition(), level, 100)
  end
end
