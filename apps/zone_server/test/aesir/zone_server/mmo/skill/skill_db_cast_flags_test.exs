defmodule Aesir.ZoneServer.Mmo.Skill.SkillDbCastFlagsTest do
  @moduledoc """
  Pins catalog cast-time, after-cast delay and targeting declarations to the
  checked-in skill DB extract. A mode without a row uses the other mode's row.
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.TestSupport.EnsembleSkill

  @extract Path.expand("../../../../support/fixtures/skill_db_cast_flags.tsv", __DIR__)
  @external_resource @extract

  @cast_time_flags [
    ignore_dex: "IgnoreDex",
    ignore_status_cast: "IgnoreStatus",
    ignore_item_cast: "IgnoreItemBonus"
  ]
  @cast_delay_flags [ignore_status_delay: "IgnoreStatus", ignore_item_delay: "IgnoreItemBonus"]
  @target_flags [
    target_trap: "TargetTrap",
    target_hidden: "TargetHidden",
    target_emperium: "TargetEmperium",
    no_target_self: "NoTargetSelf",
    allow_when_hidden: "AllowWhenHidden",
    ignore_hovering: "IgnoreHovering",
    vulture_range: "AlterRangeVulture",
    snake_eye_range: "AlterRangeSnakeEye"
  ]

  # Existing targeting mismatches by skill and mode. This list only shrinks.
  @target_allowlist %{
    {29, :pre_renewal, :ignore_hovering} => {true, false},
    {34, :pre_renewal, :ignore_hovering} => {true, false},
    {92, :renewal, :ignore_hovering} => {true, false},
    {92, :pre_renewal, :ignore_hovering} => {true, false},
    {115, :renewal, :ignore_hovering} => {true, false},
    {115, :pre_renewal, :ignore_hovering} => {true, false},
    {116, :renewal, :ignore_hovering} => {true, false},
    {116, :pre_renewal, :ignore_hovering} => {true, false},
    {117, :renewal, :ignore_hovering} => {true, false},
    {117, :pre_renewal, :ignore_hovering} => {true, false},
    {118, :renewal, :ignore_hovering} => {true, false},
    {118, :pre_renewal, :ignore_hovering} => {true, false},
    {119, :renewal, :ignore_hovering} => {true, false},
    {119, :pre_renewal, :ignore_hovering} => {true, false},
    {120, :renewal, :ignore_hovering} => {true, false},
    {120, :pre_renewal, :ignore_hovering} => {true, false},
    {121, :renewal, :ignore_hovering} => {true, false},
    {121, :pre_renewal, :ignore_hovering} => {true, false},
    {122, :renewal, :ignore_hovering} => {true, false},
    {122, :pre_renewal, :ignore_hovering} => {true, false},
    {123, :renewal, :ignore_hovering} => {true, false},
    {123, :pre_renewal, :ignore_hovering} => {true, false},
    {124, :renewal, :target_type} => {:trap, :ground},
    {124, :pre_renewal, :target_type} => {:trap, :ground},
    {131, :renewal, :target_type} => {:trap, :ground},
    {131, :pre_renewal, :target_type} => {:trap, :ground},
    {285, :renewal, :ignore_hovering} => {true, false},
    {285, :pre_renewal, :ignore_hovering} => {true, false},
    {286, :renewal, :ignore_hovering} => {true, false},
    {286, :pre_renewal, :ignore_hovering} => {true, false},
    {287, :renewal, :ignore_hovering} => {true, false},
    {287, :pre_renewal, :ignore_hovering} => {true, false},
    {484, :renewal, :ignore_hovering} => {true, false},
    {484, :pre_renewal, :ignore_hovering} => {true, false},
    {653, :renewal, :target_type} => {:self, :ground},
    {653, :pre_renewal, :target_type} => {:self, :ground},
    {687, :renewal, :target_type} => {:self, :target_ally},
    {687, :pre_renewal, :target_type} => {:self, :target_ally},
    {1011, :renewal, :target_type} => {:target_enemy, :target_any},
    {1011, :pre_renewal, :target_type} => {:target_enemy, :target_any},
    {8016, :renewal, :target_trap} => {true, false},
    {8016, :pre_renewal, :target_trap} => {true, false},
    {10_017, :renewal, :target_type} => {:self, :passive},
    {10_017, :pre_renewal, :target_type} => {:self, :passive},
    {10_018, :renewal, :target_type} => {:self, :passive},
    {10_018, :pre_renewal, :target_type} => {:self, :passive}
  }

  @target_types %{
    "Attack" => :target_enemy,
    "Ground" => :ground,
    "Passive" => :passive,
    "Self" => :self,
    "Support" => :target_ally,
    "Trap" => :trap
  }

  setup_all do
    rows = extract()

    definitions =
      for %{id: id, name: name} <- Catalog.all(),
          {:ok, module} = Catalog.module_for(name),
          module != EnsembleSkill do
        assert Map.has_key?(rows, id), "Add a row for #{name} (#{id}) to skill_db_cast_flags.tsv"
        {module, Map.fetch!(rows, id)}
      end

    [definitions: definitions]
  end

  test "catalog cast-time flags match the skill DB", %{definitions: definitions} do
    assert_matches(definitions, Keyword.keys(@cast_time_flags), %{})
  end

  test "catalog after-cast delay flags match the skill DB", %{definitions: definitions} do
    assert_matches(definitions, Keyword.keys(@cast_delay_flags), %{})
  end

  test "catalog target types and targeting flags match the skill DB", %{definitions: definitions} do
    assert_matches(definitions, [:target_type | Keyword.keys(@target_flags)], @target_allowlist)
  end

  # NPC All Heal is a monster's Self skill that Aesir aims at a friend.
  @support_allowlist MapSet.new([{687, :renewal}, {687, :pre_renewal}])

  test "catalog support skills are the skill DB's Support target type", %{
    definitions: definitions
  } do
    mismatches =
      for {module, rows} <- definitions,
          mode <- [:renewal, :pre_renewal],
          definition = module.definition(mode),
          expected = Map.fetch!(rows, mode).support,
          Definition.support?(definition) != expected,
          not MapSet.member?(@support_allowlist, {definition.id, mode}) do
        "#{definition.name} (#{definition.id}, #{mode}): support expected #{expected}"
      end

    assert mismatches == [], Enum.join(mismatches, "\n")
  end

  defp assert_matches(definitions, fields, allowlist) do
    mismatches =
      for {module, rows} <- definitions,
          mode <- [:renewal, :pre_renewal],
          definition = module.definition(mode),
          row = Map.fetch!(rows, mode),
          field <- fields,
          {expected, actual} = {Map.fetch!(row, field), Map.fetch!(definition, field)},
          expected != actual,
          Map.get(allowlist, {definition.id, mode, field}) != {expected, actual} do
        "#{definition.name} (#{definition.id}, #{mode}): #{field} expected #{inspect(expected)}, got #{inspect(actual)}"
      end

    assert mismatches == [], Enum.join(mismatches, "\n")
  end

  defp extract do
    @extract
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Map.new(fn line ->
      [
        id,
        _name,
        target_re,
        cast_re,
        delay_re,
        flags_re,
        target_pre,
        cast_pre,
        delay_pre,
        flags_pre
      ] =
        String.split(line, "\t")

      id = String.to_integer(id)
      re = row(id, target_re, cast_re, delay_re, flags_re)
      pre = row(id, target_pre, cast_pre, delay_pre, flags_pre)
      {id, %{renewal: re || pre, pre_renewal: pre || re}}
    end)
  end

  defp row(_id, "-", "-", "-", "-"), do: nil

  defp row(id, target, cast, delay, targeting) do
    flags =
      flag_values(@cast_time_flags, cast) ++
        flag_values(@cast_delay_flags, delay) ++ flag_values(@target_flags, targeting)

    flags
    |> Map.new()
    |> Map.put(:target_type, target_type(id, target, flags))
    |> Map.put(:support, target == "Support")
  end

  defp flag_values(fields, flags) do
    enabled = String.split(flags, ",")
    Enum.map(fields, fn {field, source} -> {field, source in enabled} end)
  end

  # A self-type combo that cannot target itself is aimed at an enemy.
  defp target_type(_id, "Self", flags) do
    if Keyword.fetch!(flags, :no_target_self), do: :target_enemy, else: :self
  end

  # Heal, Resurrection, Absorb Spirit Sphere, Dispell and Soul Exhale need
  # more specific targeting than their broad DB categories express.
  defp target_type(id, "Support", _flags) when id in [28, 262], do: :target_any
  defp target_type(54, "Support", _flags), do: :target_resurrection
  defp target_type(id, "Attack", _flags) when id in [289, 374], do: :target_any
  defp target_type(_id, target, _flags), do: Map.fetch!(@target_types, target)
end
