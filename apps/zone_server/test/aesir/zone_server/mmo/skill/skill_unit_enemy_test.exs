defmodule Aesir.ZoneServer.Mmo.Skill.SkillUnitEnemyTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "whether a skill-unit cell is an enemy" do
    attacker =
      build(:mob_combatant, unit_id: System.unique_integer([:positive]), map_name: "prontera")

    placer = register_player([])
    banned = register_player(combat_bans: MapSet.new([:pvp]))
    immune = register_player(attack_immune: true)

    wall = store_cell(placer, 87, :wz_icewall)
    immune_wall = store_cell(immune, 87, :wz_icewall)
    trap = store_cell(placer, 116, :ht_landmine, %{trap: %TrapState{phase: :armed}})
    used = store_cell(placer, 116, :ht_landmine, %{trap: %TrapState{phase: :used}})
    safety_wall = store_cell(placer, 12, :mg_safetywall)
    fire_pillar = store_cell(placer, 80, :wz_firepillar, %{phase: :waiting})
    {:skill_unit, gone_id} = gone = store_cell(placer, 87, :wz_icewall)
    :ok = Storage.delete_cell(gone_id)

    cases = [
      {"an Ice Wall is an enemy with no current skill or any skill but Claymore Trap", attacker,
       [{wall, nil, true}, {wall, 14, true}, {wall, 123, false}]},
      {"a live trap is an enemy only with no current skill or a skill that may hit traps",
       attacker, [{trap, nil, true}, {trap, 47, true}, {trap, 5, false}]},
      {"a used trap and a cell of any other skill are never enemies", attacker,
       [{used, nil, false}, {safety_wall, nil, false}]},
      {"a waiting Fire Pillar is a trap target only in pre-renewal", attacker,
       [{fire_pillar, nil, GameMode.mode() == :pre_renewal}]},
      {"a blocked or attack-immune attacker has no skill-unit enemy", banned,
       [{wall, nil, false}]},
      {"a blocked or attack-immune attacker has no skill-unit enemy", attacker,
       [{immune_wall, nil, false}]},
      {"a placer may attack its own Ice Wall despite its attack immunity", immune,
       [{immune_wall, nil, true}]},
      {"a cell no longer stored is no enemy", attacker, [{gone, nil, false}]},
      {"a unit that is not a skill-unit cell is no enemy under this rule", attacker,
       [{{:player, placer.unit_id}, nil, false}]}
    ]

    for {description, source, targets} <- cases,
        {ref, current_skill, expected} <- targets do
      actual = Targeting.skill_unit_enemy?(source, ref, current_skill)
      assert actual == expected, "#{description} (current skill: #{inspect(current_skill)})"
    end
  end

  defp register_player(attrs) do
    player = build(:player_state, Keyword.put(attrs, :map_name, "prontera"))
    :ok = UnitRegistry.register_player(player, self())
    build(:player_combatant, unit_id: player.character_id, map_name: player.map_name)
  end

  defp store_cell(placer, skill_id, skill_name, state \\ %{}) do
    group =
      build(:skill_unit_group,
        caster_type: :player,
        caster_id: placer.unit_id,
        skill_id: skill_id,
        skill_name: skill_name,
        state: state
      )

    :ok = Storage.insert(group)

    cell =
      build(:skill_unit_cell, group_id: group.group_id, map_name: placer.map_name, x: 1, y: 1)

    attrs =
      if skill_name == :wz_icewall,
        do: %{hp: 400, max_hp: 400, flags: [:targetable, :blocks_movement, :icewall]},
        else: TrapCombat.cell_attrs(group)

    {:ok, cell} = cell |> Map.from_struct() |> Map.merge(attrs) |> Cell.new()
    :ok = Storage.insert_cell(cell)
    {:skill_unit, cell.cell_id}
  end
end
