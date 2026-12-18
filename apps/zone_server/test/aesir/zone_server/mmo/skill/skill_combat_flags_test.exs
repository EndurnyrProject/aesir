defmodule Aesir.ZoneServer.Mmo.Skill.SkillCombatFlagsTest do
  @moduledoc """
  Pins every catalog skill's combat exceptions to the reference skill lists in
  both modes. The lists also name skills the catalog does not implement yet, so
  a skill added later fails here until it declares its exception.
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition

  # Shield Chain, Shield Boomerang, Acid Terror, Investigate, Asura Strike,
  # Sacrifice, both Dragon Breaths, Self Destruction, Shield Press, Earth Drive
  # and the monster Dragon Breath.
  @no_masteries [480, 251, 230, 266, 271, 368, 2008, 5004, 2267, 2310, 2323, 731]
  # Cart Revolution, Stave Crasher, Fallen Empire, Crescent Elbow's autospell,
  # Gate of Hell and Fire Expansion's acid.
  @forced_neutral [153, 365, 2329, 2342, 2343, 2489]
  # Investigate, Asura Strike, Shield Boomerang and Shield Chain.
  @renewal_forced_neutral [266, 271, 251, 480]
  # Cart Termination, Bomb, Reflect Shield (and the mercenary's), Hell's Plant.
  @no_add_eff [485, 229, 252, 8205, 2491]
  @range_class %{
    47 => [mob: :short],
    229 => [mob: :short],
    530 => [all: :short],
    397 => [non_player: :long]
  }

  @fields [
    :masteries,
    :def_piercing,
    :ignore_status_skill_ratio,
    :ignore_atk_percent,
    :ignore_hilt_binding,
    :ignore_weapon_element_rate,
    :ignore_edp,
    :ignore_kihop,
    :forced_neutral,
    :element_after_defense,
    :unsplit_on_plant,
    :no_add_eff,
    :range_class,
    :no_target_break,
    :self_hit_weapon,
    :knockback_on_any_hit,
    :allow_perfect_dodge,
    :ignore_heal_power,
    :ignore_target_heal_rate,
    :no_heal_matk,
    :unhalved_heal_strike
  ]

  test "catalog combat exceptions match the reference skill lists in both modes" do
    defaults = struct(Definition)

    mismatches =
      for %{name: name} <- Catalog.all(),
          {:ok, module} = Catalog.module_for(name),
          mode <- [:renewal, :pre_renewal],
          definition = module.definition(mode),
          expected_by_field = reference(mode),
          field <- @fields,
          expected =
            Map.get(
              Map.fetch!(expected_by_field, field),
              definition.id,
              Map.fetch!(defaults, field)
            ),
          actual = Map.fetch!(definition, field),
          expected != actual do
        "#{name} (#{definition.id}, #{mode}): #{field} expected #{inspect(expected)}, got #{inspect(actual)}"
      end

    assert mismatches == [], Enum.join(mismatches, "\n")
  end

  defp reference(mode) do
    renewal? = mode == :renewal

    %{
      masteries:
        Map.merge(
          values(@no_masteries, :none),
          if(renewal?, do: %{}, else: %{397 => :refine_and_star})
        ),
      def_piercing:
        Map.merge(values([266, 2553], :innate), values([254, 339, 368, 480, 3007], :never)),
      ignore_status_skill_ratio: flags([368]),
      ignore_atk_percent: flags(if renewal?, do: [368], else: []),
      ignore_hilt_binding: flags([153]),
      ignore_weapon_element_rate: flags([406]),
      ignore_edp: flags([149, 141, 406, 137, 1004]),
      ignore_kihop: flags(if renewal?, do: [397, 8218], else: []),
      forced_neutral:
        flags(if renewal?, do: @forced_neutral ++ @renewal_forced_neutral, else: @forced_neutral),
      element_after_defense: flags([368, 2008, 5004, 2267, 8012]),
      unsplit_on_plant: flags([263, 267]),
      no_add_eff: flags(if renewal?, do: @no_add_eff, else: [379 | @no_add_eff]),
      range_class: if(renewal?, do: Map.put(@range_class, 57, all: :long), else: @range_class),
      no_target_break: flags([337, 485]),
      self_hit_weapon: flags([254, 339]),
      knockback_on_any_hit: flags([370]),
      allow_perfect_dodge: flags([368]),
      # Apple of Idun; Slim Pitcher's own recipe never reads heal power.
      ignore_heal_power: flags([322]),
      # Evil Land and Apple of Idun.
      ignore_target_heal_rate: flags([670, 322]),
      # Apple of Idun, Sanctuary and Evil Land.
      no_heal_matk: flags([322, 70, 670]),
      unhalved_heal_strike: flags([670])
    }
  end

  defp flags(ids), do: values(ids, true)
  defp values(ids, value), do: Map.new(ids, &{&1, value})
end
