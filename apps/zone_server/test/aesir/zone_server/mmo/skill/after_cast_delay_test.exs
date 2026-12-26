defmodule Aesir.ZoneServer.Mmo.Skill.AfterCastDelayTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.AfterCastDelay
  alias Aesir.ZoneServer.Mmo.Skill.CastPacing
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicblow
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrShieldboomerang
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusStorage

  setup :setup_ets_tables

  test "combo skills start from 1000 ms when the table has none and lose 4 per AGI, 2 per DEX of the totals" do
    # AGI 40 + 10 from equipment, DEX 40: 1000 - 200 - 80.
    caster = caster(%{agi: 10})

    assert AfterCastDelay.resolve(caster, definition(263, []), 1) == 720
    assert AfterCastDelay.resolve(caster, definition(272, [900]), 1) == 620
    assert AfterCastDelay.resolve(caster, definition(6, [900]), 1) == 900
  end

  test "Bragi and the delay rate sum into one single-precision reduction, truncated" do
    # 720 x float32(1 - float32(0.3)) = 503.99..., not 504.
    assert AfterCastDelay.resolve(caster(%{delay_rate: -30}), definition(6, [720]), 1) == 503

    caster = caster(%{delay_rate: -10})
    bragi(caster, 20)
    assert AfterCastDelay.resolve(caster, definition(6, [720]), 1) == 503
  end

  test "Bragi shortens a Homunculus's delay too" do
    homunculus = build(:homunculus_state, world_gid: 77)

    :ok =
      StatusStorage.apply_status(:homunculus, 77, :sc_poembragi,
        val1: 10,
        val2: 0,
        val3: 50,
        state: %{delay_reduction: 50}
      )

    assert AfterCastDelay.resolve(homunculus, definition(6, [2_000]), 1) == 1_000
  end

  test "the per-skill equipment delay is added before the reduction" do
    caster = caster(%{{:skill_delay, 6} => 100, delay_rate: -50})

    assert AfterCastDelay.resolve(caster, definition(6, [500]), 1) == 300
  end

  test "a skill ignoring statuses skips Bragi; one ignoring items skips both equipment bonuses" do
    caster = caster(%{{:skill_delay, 6} => 100, delay_rate: -50})
    bragi(caster, 50)

    assert AfterCastDelay.resolve(caster, %{definition(6, [500]) | ignore_status_delay: true}, 1) ==
             300

    assert AfterCastDelay.resolve(caster, %{definition(6, [500]) | ignore_item_delay: true}, 1) ==
             250
  end

  test "a reduction of 100% or more, or a negative delay, gives 0" do
    assert AfterCastDelay.resolve(caster(%{delay_rate: -150}), definition(6, [500]), 1) == 0
    assert AfterCastDelay.resolve(caster(%{agi: 500}), definition(272, [1_000]), 1) == 0
  end

  test "a level past a one-entry table arms that entry's delay" do
    caster = caster(%{})
    definition = definition(6, [1_000])

    assert AfterCastDelay.resolve(caster, definition, 10) == 1_000
    assert CastPacing.resolved_after_cast_delay(caster, definition, 10) == 1_000
  end

  test "the Crusader link halves Shield Boomerang's 700 ms before every other reduction" do
    definition = CrShieldboomerang.definition()

    assert AfterCastDelay.resolve(link(caster(%{}), :crusader), definition, 5) == 350
    assert AfterCastDelay.resolve(link(caster(%{}), :assassin), definition, 5) == 700
    assert AfterCastDelay.resolve(caster(%{}), definition, 5) == 700

    # (350 + 100) at half, not (700 + 100) at half twice.
    geared = caster(%{{:skill_delay, 251} => 100, delay_rate: -50})
    assert AfterCastDelay.resolve(link(geared, :crusader), definition, 5) == 225
  end

  @tag game_mode: :pre_renewal
  test "the Assassin link halves classic Sonic Blow's 2 seconds except on GvG and battleground maps" do
    definition = AsSonicblow.definition()
    caster = caster(%{})
    linked = link(caster(%{}), :assassin)

    assert AfterCastDelay.resolve(caster, definition, 10) == 2_000
    assert AfterCastDelay.resolve(linked, definition, 10) == 1_000

    # A castle counts whether or not the siege runs.
    for flag <- [:gvg, :gvg_castle, :gvg_te, :gvg_te_castle, :battleground] do
      :ok = MapFlags.set_runtime("#{flag}_map", flag, true)
      assert AfterCastDelay.resolve(%{linked | map_name: "#{flag}_map"}, definition, 10) == 2_000
    end

    for flag <- [:pvp, :gvg_dungeon] do
      :ok = MapFlags.set_runtime("#{flag}_map", flag, true)
      assert AfterCastDelay.resolve(%{linked | map_name: "#{flag}_map"}, definition, 10) == 1_000
    end
  end

  defp link(caster, link) do
    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_spirit,
        val1: 5,
        val2: SoulLink.skill_id(link)
      )

    caster
  end

  defp caster(equipment) do
    build(:player_state,
      stats: %{base_stats: %{agi: 40, dex: 40}, modifiers: %{equipment: equipment}}
    )
  end

  defp bragi(caster, percent) do
    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_poembragi,
        state: %{delay_reduction: percent}
      )
  end

  defp definition(id, after_cast_delay),
    do: build(:skill_definition, id: id, max_level: 1, after_cast_delay: after_cast_delay)
end
