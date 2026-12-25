defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.DancerDanceStatusesTest do
  use ExUnit.Case, async: false

  import Aesir.ZoneServer.Factory

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Field
  alias Aesir.ZoneServer.Mmo.Skill.Unit.FieldSupport
  alias Aesir.ZoneServer.Mmo.Skills.Dancer.DcDontforgetme
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.DontForgetMe
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.FortuneKiss
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Humming
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.ServiceForYou
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @dances [:sc_humming, :sc_dontforgetme, :sc_fortunekiss, :sc_serviceforyou]
  @modules [Humming, DontForgetMe, FortuneKiss, ServiceForYou]
  @bard_songs [:sc_whistle, :sc_assncross, :sc_poembragi, :sc_appleidun]
  @slow_grace_strips [
    :sc_increaseagi,
    :sc_adrenaline,
    :sc_adrenaline2,
    :sc_spearquicken,
    :sc_twohandquicken,
    :sc_onehand,
    :sc_acceleration,
    :sc_merc_quicken
  ]
  @player_id 82_001

  setup :setup_ets_tables

  setup do
    state = PlayerState.new(character(@player_id))
    UnitRegistry.register_unit(:player, @player_id, PlayerState, state, self())
    :ok
  end

  @tag game_mode: :renewal
  test "focus ballet grants HIT from skill level" do
    level_one = entry(:sc_humming, 1)
    level_ten = entry(:sc_humming, 10)

    assert Humming.modifiers(level_one, %{}) == %{hit: 4}
    assert Humming.modifiers(level_ten, %{}) == %{hit: 40}
  end

  @tag game_mode: :renewal
  test "lady luck grants flat critical and critical damage rate from skill level" do
    level_one = entry(:sc_fortunekiss, 1)
    level_ten = entry(:sc_fortunekiss, 10)

    assert FortuneKiss.modifiers(level_one, %{}) == %{critical: 1, crit_atk_rate: 2}
    assert FortuneKiss.modifiers(level_ten, %{}) == %{critical: 10, crit_atk_rate: 20}
  end

  @tag game_mode: :renewal
  test "gypsy's kiss uses the level-ten MaxSP branch and reduces SP costs" do
    level_one = entry(:sc_serviceforyou, 1)
    level_nine = entry(:sc_serviceforyou, 9)
    level_ten = entry(:sc_serviceforyou, 10)

    assert ServiceForYou.modifiers(level_one, %{}) == %{max_sp_rate: 10, sp_cost_rate: -6}
    assert ServiceForYou.modifiers(level_nine, %{}) == %{max_sp_rate: 18, sp_cost_rate: -14}
    assert ServiceForYou.modifiers(level_ten, %{}) == %{max_sp_rate: 20, sp_cost_rate: -15}
  end

  @tag game_mode: :renewal
  test "slow grace applies converted ASPD-rate and movement penalties" do
    level_one = entry(:sc_dontforgetme, 1)
    level_ten = entry(:sc_dontforgetme, 10)

    assert DontForgetMe.modifiers(level_one, %{}) == %{aspd_rate: -3, movement_speed: 7}
    assert DontForgetMe.modifiers(level_ten, %{}) == %{aspd_rate: -30, movement_speed: 25}
  end

  @tag game_mode: :renewal
  test "dance definitions survive cleanup and form a dancer-only exclusion group" do
    for module <- @modules do
      metadata = module.metadata()
      assert metadata.no_save == false
      assert metadata.no_dispel == true
      assert metadata.remove_on_death == false
      assert metadata.remove_on_map_change == false
      assert Enum.sort(metadata.end_on_start -- @slow_grace_strips) == Enum.sort(@dances)
    end

    assert Humming.metadata().duration == 180_000
    assert FortuneKiss.metadata().duration == 180_000
    assert ServiceForYou.metadata().duration == 180_000
    assert DontForgetMe.metadata().duration == 60_000

    assert Enum.sort(DontForgetMe.metadata().end_on_start -- @dances) ==
             Enum.sort(@slow_grace_strips)
  end

  test "dancer dances survive death, map changes, and Dispel" do
    for dance <- @dances do
      assert :ok = apply_status(dance)
      assert :ok = Interpreter.remove_on_death(:player, @player_id)
      assert :ok = Interpreter.remove_on_map_change(:player, @player_id)
      assert :ok = Dispel.dispel({:player, @player_id})
      assert StatusStorage.has_status?(:player, @player_id, dance)
      Interpreter.remove_all_statuses(:player, @player_id)
    end
  end

  @tag game_mode: :pre_renewal
  test "classic dances are not saved and do not exclude one another" do
    for module <- @modules do
      assert module.metadata().no_save
      expected = if module == DontForgetMe, do: @slow_grace_strips, else: []
      assert Enum.sort(module.metadata().end_on_start) == Enum.sort(expected)
    end

    assert :ok = apply_status(:sc_humming)
    assert :ok = apply_status(:sc_fortunekiss)
    assert StatusStorage.has_status?(:player, @player_id, :sc_humming)
    assert StatusStorage.has_status?(:player, @player_id, :sc_fortunekiss)
  end

  @tag game_mode: :renewal
  test "dancer dances replace each other in both directions" do
    for first <- @dances, second <- @dances, first != second do
      assert :ok = apply_status(first)
      assert :ok = apply_status(second)

      refute StatusStorage.has_status?(:player, @player_id, first)
      assert StatusStorage.has_status?(:player, @player_id, second)
      Interpreter.remove_all_statuses(:player, @player_id)
    end
  end

  test "dancer dances leave every bard song active" do
    for bard_song <- @bard_songs, dance <- @dances do
      assert :ok = apply_status(bard_song)
      assert :ok = apply_status(dance)

      assert StatusStorage.has_status?(:player, @player_id, bard_song)
      assert StatusStorage.has_status?(:player, @player_id, dance)
      Interpreter.remove_all_statuses(:player, @player_id)
    end
  end

  @tag game_mode: :renewal
  test "slow grace strips registered speed buffs and skips unimplemented entries" do
    unimplemented = [:sc_acceleration, :sc_merc_quicken]

    for status <- unimplemented do
      assert Registry.get_definition(status) == nil
    end

    for status <- [
          :sc_increaseagi,
          :sc_spearquicken,
          :sc_twohandquicken,
          :sc_onehand,
          :sc_adrenaline,
          :sc_adrenaline2
        ] do
      assert :ok = StatusStorage.apply_status(:player, @player_id, status, duration: 30_000)
    end

    assert :ok = apply_status(:sc_dontforgetme)

    for status <- @slow_grace_strips do
      refute StatusStorage.has_status?(:player, @player_id, status)
    end
  end

  @tag game_mode: :pre_renewal
  test "a classic Slow Grace field strips each registered speed buff when it starts the debuff" do
    caster_id = @player_id + 1

    :ok =
      UnitRegistry.register_unit(
        :player,
        caster_id,
        PlayerState,
        PlayerState.new(character(caster_id)),
        self()
      )

    definition = DcDontforgetme.definition()

    group =
      build(:skill_unit_group,
        skill_id: definition.id,
        skill_name: definition.name,
        caster_id: caster_id,
        caster_type: :player,
        map_name: "prontera",
        cells: [{100, 100}],
        created_at: 0,
        expires_at: 180_000,
        handler: Field,
        state: %{
          performance: %{
            kind: :dance,
            reach: :enemy,
            status_id: :sc_dontforgetme,
            status_params: [val1: 1, val2: 9, val3: 9],
            linger_ms: 20_000
          }
        }
      )

    for status <- @slow_grace_strips, Registry.get_definition(status) != nil do
      assert :ok = StatusStorage.apply_status(:player, @player_id, status, duration: 30_000)
      assert StatusStorage.has_status?(:player, @player_id, status)

      assert :placed = FieldSupport.onplace(group, {:player, @player_id})

      assert StatusStorage.has_status?(:player, @player_id, :sc_dontforgetme)

      refute StatusStorage.has_status?(:player, @player_id, status),
             "Slow Grace left #{status} active"

      assert :ok = Interpreter.remove_status(:player, @player_id, :sc_dontforgetme)
    end
  end

  test "slow grace fails against speed up" do
    assert :ok = apply_status(:sc_speedup1)
    assert {:error, :conflict} = apply_status(:sc_dontforgetme)
    refute StatusStorage.has_status?(:player, @player_id, :sc_dontforgetme)
  end

  defp entry(type, level), do: build(:status_entry, type: type, val1: level)

  defp apply_status(status_id) do
    Interpreter.apply_status(:player, @player_id, status_id,
      val1: 1,
      caster_id: @player_id,
      bypass_resistance: true
    )
  end

  defp character(id) do
    %Character{
      id: id,
      account_id: id,
      name: "DanceTarget",
      last_map: "prontera",
      last_x: 100,
      last_y: 100,
      class: 20,
      base_level: 100,
      job_level: 50,
      sex: "F",
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10
    }
  end

  @tag game_mode: :pre_renewal
  test "classic dances read the values snapshotted at cast" do
    humming = %StatusEntry{type: :sc_humming, val1: 10, val2: 33, state: %{}}
    lady_luck = %StatusEntry{type: :sc_fortunekiss, val1: 10, val2: 30, state: %{}}
    gypsy = %StatusEntry{type: :sc_serviceforyou, val1: 10, val2: 26, val3: 51, state: %{}}
    slow_grace = %StatusEntry{type: :sc_dontforgetme, val1: 10, val2: 36, val3: 36, state: %{}}

    assert Humming.modifiers(humming, %{}) == %{hit: 33}
    assert FortuneKiss.modifiers(lady_luck, %{}) == %{critical: 30}
    assert ServiceForYou.modifiers(gypsy, %{}) == %{max_sp_rate: 26, sp_cost_rate: -51}
    assert DontForgetMe.modifiers(slow_grace, %{}) == %{aspd_rate: -36, movement_speed: 36}
  end
end
