defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkSevenwindTest do
  @moduledoc """
  Mild Wind (TK_SEVENWIND): the endow each level starts beside its marker, the
  ghost and dark endows' exclusions, and the element each mode gives a player's
  status ATK while the marker is held.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.ElementModifiers
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkSevenwind
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    stub(UnitRegistry, :get_unit_info, fn _, _ -> {:ok, %{stats: %{}}} end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), {:shown, packet})
      :ok
    end)

    {:ok, definition} = Catalog.by_id(425)
    %{definition: definition}
  end

  @endows [
    {1, :sc_earthweapon},
    {2, :sc_windweapon},
    {3, :sc_waterweapon},
    {4, :sc_fireweapon},
    {5, :sc_ghostweapon},
    {6, :sc_shadowweapon},
    {7, :sc_aspersio}
  ]

  describe "the cast" do
    test "starts the level's endow and the marker on a bare-handed caster for 5 minutes", %{
      definition: definition
    } do
      for {level, endow} <- @endows do
        caster = build(:player_state)
        id = caster.character_id
        before = System.monotonic_time(:millisecond)

        assert {:ok, ^caster} = TkSevenwind.cast(caster, :self, level, definition)

        after_ms = System.monotonic_time(:millisecond)

        for status <- [endow, :sc_sevenwind] do
          assert %StatusEntry{val1: ^level, expires_at: expires_at} =
                   StatusStorage.get_status(:player, id, status)

          assert expires_at in (before + 300_000)..(after_ms + 300_000)
        end

        assert_received {:shown, %SkillEffect{skill_id: 425, level: ^level, result: 1}}
      end
    end

    test "a failed endow shows the failure but still starts the marker", %{
      definition: definition
    } do
      caster = build(:player_state)

      assert {:ok, _caster} = TkSevenwind.cast(caster, :self, 8, definition)

      assert_received {:shown, %SkillEffect{skill_id: 425, level: 8, result: 0}}
      assert StatusStorage.has_status?(:player, caster.character_id, :sc_sevenwind)

      held = StatusStorage.get_unit_statuses(:player, caster.character_id)
      assert Enum.map(held, & &1.type) == [:sc_sevenwind]
    end
  end

  describe "the ghost and dark endows" do
    @others [
      :sc_aspersio,
      :sc_encpoison,
      :sc_fireweapon,
      :sc_waterweapon,
      :sc_windweapon,
      :sc_earthweapon
    ]

    test "replace and are replaced by every other endow, in both orders" do
      pairs =
        for endow <- [:sc_ghostweapon, :sc_shadowweapon],
            other <- [:sc_ghostweapon, :sc_shadowweapon | @others],
            other != endow,
            pair <- [{endow, other}, {other, endow}],
            uniq: true,
            do: pair

      for {{first, second}, id} <- Enum.with_index(pairs, 5_000) do
        :ok = Interpreter.apply_status(:player, id, first, duration: 30_000, val1: 5)
        :ok = Interpreter.apply_status(:player, id, second, duration: 30_000, val1: 5)

        refute StatusStorage.has_status?(:player, id, first), "#{second} kept #{first}"
        assert StatusStorage.has_status?(:player, id, second)
      end
    end

    test "coexist with Weapon Enchant, which keeps the attack element" do
      for {endow, id} <- Enum.with_index([:sc_ghostweapon, :sc_shadowweapon], 6_000),
          order <- [[endow, :sc_enchantarms], [:sc_enchantarms, endow]] do
        StatusStorage.clear_unit_statuses(:player, id)

        for status <- order,
            do: :ok = Interpreter.apply_status(:player, id, status, duration: 30_000, val1: 3)

        assert StatusStorage.has_status?(:player, id, endow)
        assert StatusStorage.has_status?(:player, id, :sc_enchantarms)

        steps = elements(build(:player_combatant, unit_id: id), {:undead, 1}, [])
        assert :fire in steps
        refute Enum.any?(steps, &(&1 in [:ghost, :shadow]))
      end
    end

    test "give a monster their element after Aspersio in the fixed priority" do
      state = build(:mob_state)

      for mode <- [:renewal, :pre_renewal] do
        assert mob_attack(state, [:sc_shadowweapon], mode) == :shadow
        assert mob_attack(state, [:sc_ghostweapon], mode) == :ghost
        assert mob_attack(state, [:sc_ghostweapon, :sc_shadowweapon], mode) == :shadow
        assert mob_attack(state, [:sc_shadowweapon, :sc_aspersio], mode) == :holy
      end
    end
  end

  describe "status ATK under the marker" do
    @describetag game_mode: :renewal

    test "renewal attributes status ATK with the endowed weapon element, not neutral" do
      plain = endowed(7_000, [:sc_fireweapon])
      marked = endowed(7_001, [:sc_fireweapon, :sc_sevenwind])

      # Both hands' status ATK first, then each hand's weapon and equipment ATK.
      assert [:neutral, :neutral | weapon] = elements(plain, {:water, 1}, [])
      assert [:fire, :fire | ^weapon] = elements(marked, {:water, 1}, [])
      assert Enum.all?(weapon, &(&1 == :fire))

      assert damage(marked, {:water, 1}) < damage(plain, {:water, 1})
    end

    test "a skill's own element leaves the status ATK on the weapon element" do
      marked = endowed(7_002, [:sc_fireweapon, :sc_sevenwind])

      assert [:fire, :fire | weapon] = elements(marked, {:water, 1}, element: :wind)
      assert Enum.all?(weapon, &(&1 == :wind))
    end
  end

  @tag game_mode: :pre_renewal
  test "classic attacks ignore the marker" do
    plain = endowed(7_100, [:sc_fireweapon])
    marked = endowed(7_101, [:sc_fireweapon, :sc_sevenwind])

    assert elements(plain, {:water, 1}, []) == elements(marked, {:water, 1}, [])
    assert damage(plain, {:water, 1}) == damage(marked, {:water, 1})
  end

  defp endowed(id, statuses) do
    for status <- statuses,
        do: :ok = Interpreter.apply_status(:player, id, status, duration: 30_000, val1: 4)

    build(:player_combatant, unit_id: id, str: 50)
  end

  defp elements(attacker, element, opts) do
    stub(ElementModifiers, :adjust_damage, fn damage, adjustment ->
      send(self(), {:element_step, adjustment.attack_element})
      call_original(ElementModifiers, :adjust_damage, [damage, adjustment])
    end)

    {:ok, _result} =
      DamageCalculator.calculate_damage(
        attacker,
        build(:mob_combatant, element: element),
        opts ++ [skip_crit: true]
      )

    drain_steps([])
  end

  defp drain_steps(steps) do
    receive do
      {:element_step, element} -> drain_steps([element | steps])
    after
      0 -> Enum.reverse(steps)
    end
  end

  defp damage(attacker, element) do
    :rand.seed(:exsss, {7, 7, 7})

    {:ok, %{damage: damage}} =
      DamageCalculator.calculate_damage(attacker, build(:mob_combatant, element: element),
        skip_crit: true
      )

    damage
  end

  defp mob_attack(state, statuses, mode) do
    entries = Enum.map(statuses, &StatusEntry.new(&1, 5, 0, 0, 0, 0, 0, nil, nil, %{}))
    MobFormulas.recalculate(state, entries, ["Atk_Ele"], mode).attack_element
  end
end
