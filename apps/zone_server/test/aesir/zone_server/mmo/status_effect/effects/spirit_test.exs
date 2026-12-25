defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.SpiritTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Spirit
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @id 7_801

  setup :setup_ets_tables

  describe "class rule" do
    test "a Knight link starts on every Knight version" do
      for job <- [:knight, :lord_knight, :baby_knight] do
        player(job)

        assert :ok = link(:knight, 3)
        assert %{val1: 3, val2: 452} = held()
        StatusStorage.clear_unit_statuses(:player, @id)
      end
    end

    test "a Knight link is refused on another class, a monster and a Homunculus" do
      player(:wizard)
      mob = build(:mob_state)
      :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())

      homunculus =
        build(:homunculus_state, lifecycle: :active, map_name: "prontera", x: 100, y: 100)

      gid = homunculus.id
      :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())

      for target <- [{:player, @id}, {:mob, mob.instance_id}, {:homunculus, gid}] do
        assert {:error, _reason} = link(target, :knight, 1)
        assert held(target) == nil
      end
    end

    test "a wrong class is refused before the held link is considered" do
      player(:knight)
      :ok = link(:knight, 5)
      held = held()

      assert {:error, _reason} = link(:wizard, 1)
      assert held() == held
    end
  end

  test "a weaker link succeeds and keeps the held one" do
    player(:knight)
    :ok = link(:knight, 5)
    held = held()

    assert :ok = link(:knight, 1)
    assert held() == held
  end

  describe "Rebirth" do
    test "raises each stat below 50 to it and leaves the higher ones" do
      player = player(:swordman_high, base_level: 65, str: 9, agi: 60)
      :ok = link(:rebirth, 5)

      assert effective(player, :str) == 50
      assert effective(player, :luk) == 50
      assert effective(player, :agi) == Stats.get_effective_stat(player.stats, :agi)
    end

    test "raises to the base level less 10 when that is under 50" do
      player = player(:swordman_high, base_level: 40, str: 9, agi: 60)
      :ok = link(:rebirth, 5)

      assert effective(player, :str) == 30
      assert effective(player, :agi) == Stats.get_effective_stat(player.stats, :agi)
    end

    test "is refused when its target left while it was being started" do
      link = %StatusEntry{type: :sc_spirit, val1: 5, val2: SoulLink.skill_id(:rebirth)}
      gone = {:player, System.unique_integer([:positive])}

      assert Spirit.on_apply(gone, link, %{}) == {:error, :target_not_found}
    end

    test "raises nothing below base level 11" do
      player = player(:swordman_high, base_level: 5, str: 1)
      :ok = link(:rebirth, 5)

      assert effective(player, :str) == Stats.get_effective_stat(player.stats, :str)
    end

    test "counts a held food as part of the stat, and no other status" do
      player = player(:swordman_high, base_level: 65, str: 9, agi: 9)
      :ok = start(:sc_strfood, 5)
      :ok = start(:sc_increaseagi, 10)

      stats = Calculator.calculate_stats(player.stats, @id)
      :ok = UnitRegistry.update_unit_state(:player, @id, %{player | stats: stats})
      :ok = link(:rebirth, 5)

      assert effective(player, :str) == 50
      # Increase AGI 10 is worth 12 AGI on top of the raised stat.
      assert effective(player, :agi) == 62
    end

    test "raises a stat that equipment took below 0 from 0, and keeps the amount without it" do
      player = player(:swordman_high, base_level: 65, job_level: 1, str: 3)
      # Masamune takes 5 STR in both modes.
      worn = [%InventoryItem{id: 1, nameid: 1165, amount: 1, equip: 34}]
      armed = Calculator.calculate_stats(player.stats, @id, worn)
      :ok = UnitRegistry.update_unit_state(:player, @id, %{player | stats: armed})
      :ok = link(:rebirth, 5)

      assert armed |> Calculator.calculate_stats(@id, worn) |> Stats.get_effective_stat(:str) ==
               50

      # 3 + 50
      assert armed |> Calculator.calculate_stats(@id, []) |> Stats.get_effective_stat(:str) == 53
    end

    test "ends with Blessing and with Increase AGI, which keep any other link" do
      for status <- [:sc_blessing, :sc_increaseagi] do
        player(:swordman_high, base_level: 65)
        :ok = link(:rebirth, 5)
        :ok = start(status, 10)
        assert held() == nil

        player(:knight)
        :ok = link(:knight, 5)
        :ok = start(status, 10)
        assert %{val2: 452} = held()
        StatusStorage.clear_unit_statuses(:player, @id)
      end
    end
  end

  test "a link is not saved, and ends on death and when Hermode clears its holder's buffs" do
    player(:knight)
    assert Registry.get_definition(:sc_spirit).no_save

    :ok = link(:knight, 5)
    :ok = Interpreter.remove_on_death(:player, @id)
    assert held() == nil

    :ok = link(:knight, 5)
    :ok = ClearBuffs.clear({:player, @id}, [:hermode])
    assert held() == nil
  end

  defp player(job, attrs \\ []) do
    {:ok, class} = AvailableJobs.job_name_to_id(job)

    character = %Character{
      id: @id,
      account_id: @id,
      name: "Linked",
      class: class,
      base_level: 50,
      job_level: 50,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      hp: 40,
      sp: 11,
      last_map: "prontera",
      last_x: 100,
      last_y: 100
    }

    player = character |> struct!(attrs) |> PlayerState.new()
    :ok = UnitRegistry.register_player(player, self())
    player
  end

  defp link(target \\ {:player, @id}, link, level)

  defp link({unit_type, unit_id}, link, level) do
    Interpreter.apply_status(unit_type, unit_id, :sc_spirit,
      val1: level,
      val2: SoulLink.skill_id(link),
      duration: 150_000
    )
  end

  defp start(status, level) do
    Interpreter.apply_status(:player, @id, status,
      val1: level,
      duration: 60_000,
      bypass_resistance: true
    )
  end

  defp held({unit_type, unit_id} \\ {:player, @id}),
    do: StatusStorage.get_status(unit_type, unit_id, :sc_spirit)

  defp effective(player, stat) do
    player.stats |> Calculator.calculate_stats(@id) |> Stats.get_effective_stat(stat)
  end
end
