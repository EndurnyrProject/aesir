defmodule Aesir.ZoneServer.Unit.Player.StatsTest do
  use ExUnit.Case, async: true
  import Mimic
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.NoEquip
  alias Aesir.ZoneServer.Mmo.ItemManagement.RandomOptions
  alias Aesir.ZoneServer.Mmo.ItemManagement.RandomOptions.Option
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Refine.RefineDatabase
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Unit.Player.Appearance
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.EquipmentFold
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.Player.WeaponHand
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule AspdIntPassive do
    @moduledoc false
    use Aesir.ZoneServer.Mmo.Skill,
      id: 9_900_010,
      name: :test_aspd_int_passive,
      display_name: "Test ASPD/INT Passive",
      max_level: 10,
      target_type: :passive

    alias Aesir.ZoneServer.Mmo.Skill.Passive

    @behaviour Passive

    @impl Passive
    def aspd_bonus(level, _ctx), do: 40 * level

    @impl Passive
    def int_bonus(level, _ctx), do: 2 * level

    @impl Passive
    def str_bonus(level, _ctx), do: level
  end

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  # Real equip.yml ids.
  @sword 1101
  @knife 1201
  @mace 1501
  @javelin 1401
  @lance 1410
  @bow 1701
  @guard 2101
  @cotton_shirt 2301
  @soul_staff 1472
  # Headgear and garment items with known view values.
  @wedding_veil 2206
  @sunglasses 2201
  @flu_mask 2218
  @muffler 2501
  # Two-handed bow that has a non-zero view (11) — used for the shield_view bug test.
  @ixion_wing 18_129

  # EQP position bitmasks.
  @right_hand 2
  @left_hand 32
  @both_hand 34
  @armor_pos 16
  @head_top_pos 256
  @head_mid_pos 512
  @head_low_pos 1
  @garment_pos 4
  @ammo_pos 32_768

  defp mode_value(renewal, pre_renewal) do
    %{renewal: renewal, pre_renewal: pre_renewal}[GameMode.mode()]
  end

  defp equipped(nameid, equip) do
    %InventoryItem{nameid: nameid, amount: 1, equip: equip, identify: 1}
  end

  defp refined(nameid, equip, refine) do
    %InventoryItem{nameid: nameid, amount: 1, equip: equip, identify: 1, refine: refine}
  end

  defp equipped_row(id, nameid, equip, refine \\ 0) do
    %InventoryItem{
      id: id,
      nameid: nameid,
      amount: 1,
      equip: equip,
      identify: 1,
      refine: refine
    }
  end

  defp base_character do
    %Character{
      id: 1,
      name: "Crusader",
      account_id: 1,
      last_map: "prontera",
      last_x: 100,
      last_y: 100,
      class: 0,
      base_level: 1,
      job_level: 1,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      hp: 40,
      sp: 11
    }
  end

  defp combat_stats(equipment_modifiers, status_modifiers \\ %{}, base_stats \\ %{}) do
    %Stats{
      base_stats: Map.merge(%{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0}, base_stats),
      progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
      derived_stats: %{max_hp: 1, max_sp: 1},
      equipment: %Equipment{},
      modifiers: %{
        equipment: equipment_modifiers,
        status_effects: status_modifiers,
        job_bonuses: %{}
      }
    }
    |> Calculator.calculate_combat_stats()
    |> Map.fetch!(:combat_stats)
  end

  describe "from_character/1" do
    test "creates Stats struct from Character model" do
      character = %Character{
        name: "Crusader",
        last_map: "prontera",
        str: 10,
        agi: 15,
        vit: 20,
        int: 25,
        dex: 12,
        luk: 8,
        base_level: 50,
        job_level: 30,
        base_exp: 1000,
        job_exp: 500,
        hp: 800,
        sp: 300,
        # Novice
        class: 0
      }

      stats = Stats.from_character(character)

      assert stats.base_stats.str == 10
      assert stats.base_stats.agi == 15
      assert stats.base_stats.vit == 20
      assert stats.base_stats.int == 25
      assert stats.base_stats.dex == 12
      assert stats.base_stats.luk == 8

      assert stats.progression.base_level == 50
      assert stats.progression.job_level == 30
      assert stats.progression.base_exp == 1000
      assert stats.progression.job_exp == 500

      assert stats.current_state.hp == min(character.hp, stats.derived_stats.max_hp)
      assert stats.current_state.sp == min(character.sp, stats.derived_stats.max_sp)

      # Should have calculated derived stats
      assert stats.derived_stats.max_hp > 0
      assert stats.derived_stats.max_sp > 0
      assert stats.derived_stats.aspd > 0
    end

    test "equipment folding does not use UTC clocks or timers" do
      source =
        "../../../../../lib/aesir/zone_server/unit/player/stats.ex"
        |> Path.expand(__DIR__)
        |> File.read!()

      for forbidden <- [
            "System.monotonic_time",
            "System.system_time",
            "DateTime.utc_now",
            "NaiveDateTime.utc_now",
            "Process.send_after",
            ":erlang.send_after",
            ":erlang.start_timer"
          ] do
        refute source =~ forbidden
      end
    end

    test "from_character carries status_point into progression" do
      character = %Character{
        base_level: 1,
        job_level: 1,
        base_exp: 0,
        job_exp: 0,
        class: 0,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        hp: 40,
        sp: 11,
        status_point: 25,
        skill_point: 0,
        weapon: 0,
        shield: 0
      }

      stats = Stats.from_character(character)
      assert stats.progression.status_point == 25
    end

    @tag game_mode: :renewal
    test "loads trait stats, trait_point, and ap into runtime state" do
      # Dragon Knight (trait job) at base level 200 so the recomputed max_ap
      # (base_ap table = 200) is high enough that the loaded ap survives the clamp.
      character = %Character{
        base_level: 200,
        job_level: 1,
        base_exp: 0,
        job_exp: 0,
        class: 4252,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        hp: 40,
        sp: 11,
        pow: 30,
        sta: 4,
        wis: 5,
        spl: 6,
        con: 7,
        crt: 8,
        trait_point: 12,
        ap: 5,
        max_ap: 200
      }

      stats = Stats.from_character(character)

      assert stats.base_stats.pow == 30
      assert stats.base_stats.sta == 4
      assert stats.base_stats.wis == 5
      assert stats.base_stats.spl == 6
      assert stats.base_stats.con == 7
      assert stats.base_stats.crt == 8
      assert stats.progression.trait_point == 12
      assert stats.current_state.ap == 5
    end

    @tag game_mode: :renewal
    test "row 26: a trait job's max_ap equals the base_ap table value at its level" do
      character = %Character{
        base_level: 200,
        job_level: 1,
        class: 4252,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        hp: 40,
        sp: 11
      }

      stats = Stats.from_character(character)

      assert stats.derived_stats.max_ap == 200
    end

    test "row 26: a non-trait job's max_ap is 0" do
      character = %Character{
        base_level: 99,
        job_level: 50,
        class: 0,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        hp: 40,
        sp: 11
      }

      stats = Stats.from_character(character)

      assert stats.derived_stats.max_ap == 0
    end

    @tag game_mode: :renewal
    test "ap is clamped down to max_ap (trait job over cap, non-trait job to 0)" do
      over_cap = %Character{
        base_level: 200,
        job_level: 1,
        class: 4252,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        hp: 40,
        sp: 11,
        ap: 9999
      }

      non_trait = %Character{
        base_level: 99,
        job_level: 50,
        class: 0,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        hp: 40,
        sp: 11,
        ap: 5
      }

      assert Stats.from_character(over_cap).current_state.ap == 200
      assert Stats.from_character(non_trait).current_state.ap == 0
    end

    @tag game_mode: :pre_renewal
    test "classic construction keeps trait-derived combat slots and AP inert on an available job" do
      character = %Character{
        base_character()
        | class: 1,
          base_level: 99,
          pow: 30,
          sta: 4,
          wis: 5,
          spl: 6,
          con: 7,
          crt: 8,
          trait_point: 12,
          ap: 5,
          max_ap: 200
      }

      stats = Stats.from_character(character)

      for stat <- [:patk, :smatk, :res, :mres, :hplus, :crate],
          do: assert(Map.fetch!(stats.combat_stats, stat) == 0)

      assert stats.base_stats.pow == 30
      assert stats.progression.trait_point == 12
      assert stats.current_state.ap == 0
      assert stats.derived_stats.max_ap == 0
    end

    test "denormalizes the option riding bit into stats.riding" do
      mounted = %Character{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1, class: 0, option: 32}
      grounded = %Character{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1, class: 0, option: 0}

      assert Stats.from_character(mounted).riding == true
      assert Stats.from_character(grounded).riding == false
    end

    test "initializes empty modifiers" do
      character = %Character{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1, class: 0}
      stats = Stats.from_character(character)

      assert stats.modifiers.equipment == %{}
      assert stats.modifiers.status_effects == %{}
      assert stats.equip_autobonuses == %{}
      assert stats.active_autobonuses == %{}
      assert stats.script_effects == []
      assert stats.unequip_effects == %{}

      assert stats.modifiers.job_bonuses ==
               %{
                 str: 0,
                 agi: 0,
                 vit: 0,
                 int: 0,
                 dex: 0,
                 luk: 0,
                 pow: 0,
                 sta: 0,
                 wis: 0,
                 spl: 0,
                 con: 0,
                 crt: 0
               }
    end
  end

  defp super_novice_stats(job_id, job_level) do
    %Stats{
      base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      progression: %{
        base_level: 99,
        job_level: job_level,
        base_exp: 0,
        job_exp: 0,
        job_id: job_id,
        learned_skills: %{}
      },
      current_state: %{hp: 1, sp: 1},
      equipment: %Equipment{},
      modifiers: %Modifiers{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
    }
  end

  # The effective STR..LUK of a player who never died minus one who died once.
  defp never_died_bonus(job_id, job_level) do
    player_id = 92_001
    stub(Interpreter, :get_all_modifiers, fn :player, ^player_id, _target -> %{} end)

    for deaths <- [0, 1] do
      player = %PlayerState{character_id: player_id, vars: %{DieCounter.var() => deaths}}

      stub(UnitRegistry, :get_unit, fn :player, ^player_id ->
        {:ok, {PlayerState, player, self()}}
      end)

      stats = Calculator.calculate_stats(super_novice_stats(job_id, job_level), player_id, [])
      Enum.map([:str, :agi, :vit, :int, :dex, :luk], &Stats.get_effective_stat(stats, &1))
    end
    |> then(fn [never, once] -> Enum.zip_with(never, once, &(&1 - &2)) end)
  end

  describe "calculate_stats/1" do
    test "recalculates all derived stats from base values" do
      stats = %Stats{
        base_stats: %{str: 20, agi: 15, vit: 25, int: 30, dex: 10, luk: 5},
        progression: %{
          base_level: 40,
          job_level: 20,
          base_exp: 500,
          job_exp: 200,
          job_id: 0,
          learned_skills: %{}
        },
        current_state: %{hp: 600, sp: 250},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      # Should calculate HP based on JobData and VIT
      # JobData.get_base_hp(0, 40) = 235
      # Novice doesn't have job bonuses at level 20, so effective VIT=25
      # With VIT=25: 235 * (1.0 + 25 * 0.01) = 235 * 1.25 = 293.75 -> 293
      assert updated_stats.derived_stats.max_hp == 293

      # Should calculate SP based on JobData and INT
      # JobData.get_base_sp(0, 40) = 50
      # Novice doesn't have job bonuses at level 20, so effective INT=30
      # With INT=30: 50 * (1.0 + 30 * 0.01) = 50 * 1.30 = 65
      assert updated_stats.derived_stats.max_sp == 65
    end

    test "ensures minimum HP/SP values" do
      stats = %Stats{
        base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 1,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        current_state: %{hp: 1, sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      assert updated_stats.derived_stats.max_hp >= 1
      assert updated_stats.derived_stats.max_sp >= 1
    end

    test "bumps the generation only when the full-recalculation inputs change" do
      stats = %Stats{
        base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 1,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        current_state: %{hp: 1, sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      once = Calculator.calculate_stats(stats)
      again = Calculator.calculate_stats(once)
      raised = Calculator.calculate_stats(put_in(again.base_stats.vit, 2))
      mounted = Calculator.calculate_stats(%{raised | riding: true})

      assert Enum.map([once, again, raised, mounted], & &1.generation) == [1, 1, 2, 3]
    end

    test "a status that forces a full recalculation bumps the generation, others do not" do
      player_id = 91_001
      stub(Interpreter, :get_all_modifiers, fn :player, ^player_id, _target -> %{} end)

      stats = %Stats{
        base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 1,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        current_state: %{hp: 1, sp: 1},
        equipment: %Equipment{},
        modifiers: %Modifiers{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      base = Calculator.calculate_stats(stats, player_id, [])
      :ok = StatusStorage.apply_status(:player, player_id, :sc_blessing, val1: 1)
      blessed = Calculator.calculate_stats(base, player_id, [])
      :ok = StatusStorage.apply_status(:player, player_id, :sc_berserk)
      berserk = Calculator.calculate_stats(blessed, player_id, [])
      ticked = Calculator.calculate_stats(berserk, player_id, [])
      :ok = StatusStorage.remove_status(:player, player_id, :sc_berserk)
      ended = Calculator.calculate_stats(ticked, player_id, [])

      assert Enum.map([base, blessed, berserk, ticked, ended], & &1.generation) ==
               [1, 1, 2, 2, 3]
    end

    test "learning an active skill is no full recalculation, learning a passive one is" do
      {:ok, bash} = Catalog.by_name(:sm_bash)
      {:ok, sword} = Catalog.by_name(:sm_sword)
      base = Calculator.calculate_stats(super_novice_stats(0, 1))

      active =
        Calculator.calculate_stats(put_in(base.progression.learned_skills, %{bash.id => 1}))

      passive =
        Calculator.calculate_stats(put_in(base.progression.learned_skills, %{sword.id => 1}))

      assert {active.generation, passive.generation} == {base.generation, base.generation + 1}
    end

    test "a Super Novice who never died gets +10 to every base stat from job level 70" do
      assert never_died_bonus(23, 70) == List.duplicate(10, 6)
      assert never_died_bonus(23, 69) == List.duplicate(0, 6)
      assert never_died_bonus(0, 70) == List.duplicate(0, 6)
    end

    @tag game_mode: :renewal
    test "an expanded Super Novice who never died gets the bonus at any job level" do
      {:ok, expanded} = AvailableJobs.job_name_to_id(:super_novice_e)

      assert never_died_bonus(expanded, 1) == List.duplicate(10, 6)
    end

    test "changed?/2 ignores the generation" do
      stats = %Stats{generation: 1, riding: false}

      refute Stats.changed?(stats, %{stats | generation: 2})
      assert Stats.changed?(stats, %{stats | riding: true})
    end
  end

  describe "get_effective_stat/2" do
    test "returns base stat when no modifiers" do
      stats = %Stats{
        base_stats: %{str: 15, agi: 20, vit: 10, int: 25, dex: 12, luk: 8},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}},
        equipment: %Equipment{}
      }

      assert Stats.get_effective_stat(stats, :str) == 15
      assert Stats.get_effective_stat(stats, :agi) == 20
      assert Stats.get_effective_stat(stats, :vit) == 10
      assert Stats.get_effective_stat(stats, :int) == 25
      assert Stats.get_effective_stat(stats, :dex) == 12
      assert Stats.get_effective_stat(stats, :luk) == 8
    end

    test "includes all modifier types" do
      stats = %Stats{
        base_stats: %{str: 10, agi: 15, vit: 20, int: 25, dex: 12, luk: 8},
        modifiers: %{
          equipment: %{str: 5, agi: 3},
          status_effects: %{str: 2, vit: -1},
          job_bonuses: %{str: 3, int: 4}
        },
        equipment: %Equipment{}
      }

      # STR: 10 (base) + 5 (equipment) + 2 (status) + 3 (job) = 20
      assert Stats.get_effective_stat(stats, :str) == 20

      # AGI: 15 (base) + 3 (equipment) = 18
      assert Stats.get_effective_stat(stats, :agi) == 18

      # VIT: 20 (base) - 1 (status) = 19
      assert Stats.get_effective_stat(stats, :vit) == 19

      # INT: 25 (base) + 4 (job) = 29
      assert Stats.get_effective_stat(stats, :int) == 29

      # DEX: 12 (base, no modifiers) = 12
      assert Stats.get_effective_stat(stats, :dex) == 12
    end

    test "includes the passive skill bonus for the stat" do
      stats = %Stats{
        base_stats: %{str: 10, agi: 15, vit: 20, int: 25, dex: 12, luk: 8},
        modifiers: %{
          equipment: %{},
          status_effects: %{},
          job_bonuses: %{},
          passive: %{dex: 5}
        },
        equipment: %Equipment{}
      }

      # DEX: 12 (base) + 5 (passive) = 17
      assert Stats.get_effective_stat(stats, :dex) == 17
      # A stat with no passive contribution is unaffected
      assert Stats.get_effective_stat(stats, :str) == 10
    end

    test "aggregates trait stats (base + job bonus) like classic stats" do
      stats = %Stats{
        base_stats: %{
          str: 1,
          agi: 1,
          vit: 1,
          int: 1,
          dex: 1,
          luk: 1,
          pow: 30,
          sta: 4,
          wis: 5,
          spl: 6,
          con: 7,
          crt: 8
        },
        modifiers: %{
          equipment: %{},
          status_effects: %{},
          job_bonuses: %{pow: 5}
        },
        equipment: %Equipment{}
      }

      # POW: 30 (base) + 5 (job bonus)
      assert Stats.get_effective_stat(stats, :pow) == 35
      # No job bonus -> equals base
      assert Stats.get_effective_stat(stats, :sta) == 4
      assert Stats.get_effective_stat(stats, :wis) == 5
      assert Stats.get_effective_stat(stats, :spl) == 6
      assert Stats.get_effective_stat(stats, :con) == 7
      assert Stats.get_effective_stat(stats, :crt) == 8
    end

    test "handles missing modifiers gracefully" do
      stats = %Stats{
        base_stats: %{str: 10, agi: 15, vit: 20, int: 25, dex: 12, luk: 8},
        modifiers: %{
          equipment: %{str: 5},
          status_effects: %{},
          job_bonuses: %{int: 3}
        },
        equipment: %Equipment{}
      }

      # 10 + 5
      assert Stats.get_effective_stat(stats, :str) == 15
      # 15 + 0
      assert Stats.get_effective_stat(stats, :agi) == 15
      # 25 + 3
      assert Stats.get_effective_stat(stats, :int) == 28
    end

    test "every stat is capped at 0..65535 before statuses add to it, and again after" do
      for stat <- [:str, :agi, :vit, :int, :dex, :luk, :pow, :sta, :wis, :spl, :con, :crt],
          {allocated, equipment, status, expected} <- [
            {3, -5, 0, 0},
            {3, -5, 10, 10},
            {5, 0, -20, 0},
            {65_530, 10, -35, 65_500},
            {65_530, 0, 10, 65_535}
          ] do
        stats = %Stats{
          base_stats: %{stat => allocated},
          modifiers: %Modifiers{
            equipment: %{stat => equipment},
            status_effects: %{stat => status}
          },
          equipment: %Equipment{}
        }

        assert Stats.get_effective_stat(stats, stat) == expected
      end
    end
  end

  describe "rAthena HP formula accuracy" do
    test "calculates HP correctly for level 1 character" do
      stats = %Stats{
        base_stats: %{vit: 1, str: 1, agi: 1, int: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 1,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      # Level 1: JobData.get_base_hp(0, 1) = 40, with VIT=1: 40 * (1.0 + 1*0.01) = 40.4 -> 40
      assert updated_stats.derived_stats.max_hp == 40
    end

    test "calculates HP correctly for higher level character" do
      stats = %Stats{
        base_stats: %{vit: 50, str: 1, agi: 1, int: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 75,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      # Level 75: JobData.get_base_hp(0, 75) = 410, with VIT=50: 410 * (1.0 + 50*0.01) = 410 * 1.5 = 615
      assert updated_stats.derived_stats.max_hp == 615
    end

    test "calculates HP correctly for max novice level" do
      stats = %Stats{
        base_stats: %{vit: 99, str: 1, agi: 1, int: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 99,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      # Level 99: JobData.get_base_hp(0, 99) = 530, with VIT=99: 530 * (1.0 + 99*0.01) = 530 * 1.99 = 1054.7 -> 1054
      assert updated_stats.derived_stats.max_hp == 1054
    end
  end

  describe "rAthena SP formula accuracy" do
    test "calculates SP correctly for level 1 character" do
      stats = %Stats{
        base_stats: %{int: 1, str: 1, agi: 1, vit: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 1,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      # Level 1: JobData.get_base_sp(0, 1) = 11, with INT=1: 11 * (1.0 + 1*0.01) = 11.11 -> 11
      assert updated_stats.derived_stats.max_sp == 11
    end

    test "calculates SP correctly for higher level character" do
      stats = %Stats{
        base_stats: %{int: 80, str: 1, agi: 1, vit: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 60,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      # Level 60: JobData.get_base_sp(0, 60) = 70, with INT=80: 70 * (1.0 + 80*0.01) = 70 * 1.8 = 126
      assert updated_stats.derived_stats.max_sp == 126
    end

    test "calculates SP correctly for max novice level" do
      stats = %Stats{
        base_stats: %{int: 99, str: 1, agi: 1, vit: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 99,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      updated_stats = Calculator.calculate_stats(stats)

      # Novice level 99: JobData.get_base_sp(0, 99) = 109
      # With INT=99: 109 * (1.0 + 99*0.01) = 109 * 1.99 = 216.91 -> 216
      assert updated_stats.derived_stats.max_sp == 216
    end
  end

  describe "modifier system" do
    test "job bonuses resolve to the cumulative running total for the job level" do
      stats = %Stats{
        base_stats: %{str: 10, agi: 10, vit: 10, int: 10, dex: 10, luk: 10},
        progression: %{
          base_level: 1,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = Calculator.apply_job_bonuses(stats)

      assert result.modifiers.job_bonuses ==
               %{
                 str: 0,
                 agi: 0,
                 vit: 0,
                 int: 0,
                 dex: 0,
                 luk: 0,
                 pow: 0,
                 sta: 0,
                 wis: 0,
                 spl: 0,
                 con: 0,
                 crt: 0
               }
    end

    test "equipment modifiers remain unchanged (placeholder)" do
      stats = %Stats{
        base_stats: %{str: 10, agi: 10, vit: 10, int: 10, dex: 10, luk: 10},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = EquipmentFold.apply_equipment_modifiers(stats)
      assert result == stats
    end

    test "an empty worn cache clears only derived equipment runtime maps" do
      stats = %Stats{
        worn_items: [],
        modifiers: %{equipment: %{atk: 9}, status_effects: %{def: 4}, job_bonuses: %{str: 2}},
        equip_autobonuses: %{{7, 0} => %{primary: []}},
        active_autobonuses: %{{7, 0} => 3},
        unequip_effects: %{{7, 0} => %{source_order: {0, 0}, effects: []}}
      }

      result = EquipmentFold.apply_equipment_modifiers(stats, nil)

      assert result.modifiers == stats.modifiers
      assert result.equip_autobonuses == %{}
      assert result.active_autobonuses == %{}
      assert result.unequip_effects == %{}
    end

    test "status effects remain unchanged (placeholder)" do
      stats = %Stats{
        base_stats: %{str: 10, agi: 10, vit: 10, int: 10, dex: 10, luk: 10},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = Calculator.apply_status_effects(stats)
      assert result == stats
    end
  end

  describe "combat stats calculation" do
    test "calculates combat stats based on base stats" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.hit == mode_value(175, 1)
      assert result.combat_stats.flee == mode_value(100, 1)
      assert result.combat_stats.critical == 1
      assert result.combat_stats.atk == 0
      assert result.combat_stats.def == 0
      refute result.combat_stats.ignore_size_penalty
      refute result.combat_stats.max_weapon_damage
    end

    test "bHitRate scales the computed Hit after flat contributions" do
      assert combat_stats(%{hit: 25, hit_rate: 20}).hit == mode_value(240, 30)
      assert combat_stats(%{hit: 25}).hit == mode_value(200, 25)
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal scales base and equipment MATK by the MATK rate, adds status MATK, then amplifies" do
      baseline = combat_stats(%{matk: 20}, %{}, %{int: 50})

      rated =
        combat_stats(%{matk: 20, matk_rate: 10}, %{matk: 7, matk_rate: 20, base_matk_rate: 25}, %{
          int: 50
        })

      expected = fn base -> div((div(base * 130, 100) + 7) * 125, 100) end
      assert rated.matk_min == expected.(baseline.matk_min)
      assert rated.matk_max == expected.(baseline.matk_max)
    end

    @tag game_mode: :renewal
    test "status base_matk_rate scales base plus weapon MATK before flat MATK" do
      wmatk = %{wmatk_min: 40, wmatk_max: 60}
      baseline = combat_stats(wmatk, %{}, %{int: 50})
      result = combat_stats(Map.put(wmatk, :matk, 20), %{base_matk_rate: 50}, %{int: 50})

      assert result.matk_min == div(baseline.matk_min * 150, 100) + 20
      assert result.matk_max == div(baseline.matk_max * 150, 100) + 20
      assert result.heal_matk_min == baseline.heal_matk_min
      assert result.heal_matk_max == baseline.heal_matk_max
    end

    @tag game_mode: :renewal
    test "equipment and status matk_rate sum before scaling final MATK" do
      base = %{wmatk_min: 40, wmatk_max: 60, matk: 20}
      baseline = combat_stats(base, %{}, %{int: 50})
      result = combat_stats(Map.put(base, :matk_rate, 10), %{matk_rate: 20}, %{int: 50})

      assert result.matk_min == div(baseline.matk_min * 130, 100)
      assert result.matk_max == div(baseline.matk_max * 130, 100)
      assert result.heal_matk_min == baseline.heal_matk_min
    end

    test "status mdef2_rate scales soft MDEF" do
      baseline = combat_stats(%{}, %{}, %{int: 50, vit: 30})
      result = combat_stats(%{}, %{mdef2_rate: -60}, %{int: 50, vit: 30})

      assert baseline.soft_mdef > 0
      assert result.soft_mdef == div(baseline.soft_mdef * 40, 100)
    end

    test "positive equipment DEF rate scales only equipment hard DEF" do
      assert combat_stats(%{def: 81, def_rate: 50}).def == 121
    end

    test "equipment hard DEF is unchanged without a DEF rate" do
      assert combat_stats(%{def: 81}).def == 81
    end

    test "negative equipment DEF rate reduces equipment hard DEF" do
      assert combat_stats(%{def: 81, def_rate: -25}).def == 60
    end

    test "equipment DEF rates at or below minus 100 floor equipment hard DEF at zero" do
      for rate <- [-100, -150] do
        assert combat_stats(%{def: 81, def_rate: rate}).def == 0
      end
    end

    test "equipment DEF rate leaves derived and status hard DEF, soft DEF input, and MDEF unscaled" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 40, int: 20, dex: 10, luk: 0},
        progression: %{base_level: 60, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{
          equipment: %{def: 80, def_rate: 50, mdef: 7},
          status_effects: %{def: 11, mdef: 3},
          job_bonuses: %{}
        }
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.def == 131
      assert result.combat_stats.soft_def == mode_value(50, 40)
      assert result.combat_stats.mdef == 10
      assert result.combat_stats.soft_mdef == mode_value(45, 40)
      assert result.base_stats.vit == 40
    end

    test "status DEF and MDEF overrides replace the composed values" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 40, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 60, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{
          equipment: %{def: 80, def_rate: 50, mdef: 7},
          status_effects: %{def: 11, mdef: 3, def_override: 90, mdef_override: 90},
          job_bonuses: %{}
        }
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.def == 90
      assert result.combat_stats.mdef == 90

      without = put_in(stats.modifiers.status_effects, %{def: 11, mdef: 3})
      assert Calculator.calculate_combat_stats(without).combat_stats.def == 131
    end

    test "folds physical damage flags from status modifiers" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{
          equipment: %{},
          status_effects: %{ignore_size_penalty: true, max_weapon_damage: true},
          job_bonuses: %{}
        }
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.ignore_size_penalty
      assert result.combat_stats.max_weapon_damage
    end

    test "applies status effect modifiers to combat stats" do
      # Create stats with status effect modifiers
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{
          equipment: %{},
          status_effects: %{hit: 10, flee: 10, critical: 10, atk: 10, def: 10},
          job_bonuses: %{}
        }
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.hit == mode_value(185, 10)
      assert result.combat_stats.flee == mode_value(110, 11)
      assert result.combat_stats.critical == 11
      assert result.combat_stats.atk == 10
      assert result.combat_stats.def == 10
    end

    test "folds the passive ATK mastery into atk and exposes passive_atk" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{2 => 5}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: Stats.equipment_from_inventory([equipped(@sword, @right_hand)]),
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = Calculator.calculate_combat_stats(stats)

      # SM_SWORD (id 2) level 5 with a one-handed sword grants 4 * 5 = 20 ATK
      assert result.combat_stats.passive_atk == 20
      assert result.combat_stats.atk == 20
    end

    test "passive_atk is 0 when the equipped weapon does not match the mastery" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{2 => 5}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: Stats.equipment_from_inventory([equipped(@bow, @both_hand)]),
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.passive_atk == 0
      assert result.combat_stats.atk == 0
    end

    test "converts Mace Mastery's internal critical tenths at the display boundary" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{65 => 5}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: Stats.equipment_from_inventory([equipped(@mace, @right_hand)]),
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.critical == mode_value(6, 1)
    end

    test "Spear Mastery grants +4 per level on foot with a one-handed spear" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{55 => 10}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: Stats.equipment_from_inventory([equipped(@javelin, @right_hand)]),
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}},
        riding: false
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.passive_atk == 40
      assert result.combat_stats.atk == 40
    end

    test "Spear Mastery grants +5 per level while riding, one-handed or two-handed spear" do
      one_handed = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{55 => 10}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: Stats.equipment_from_inventory([equipped(@javelin, @right_hand)]),
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}},
        riding: true
      }

      two_handed = %{
        one_handed
        | equipment: Stats.equipment_from_inventory([equipped(@lance, @both_hand)])
      }

      assert Calculator.calculate_combat_stats(one_handed).combat_stats.atk == 50
      assert Calculator.calculate_combat_stats(two_handed).combat_stats.atk == 50
    end

    test "Spear Mastery grants no bonus with a non-spear weapon, mounted or not" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{55 => 10}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: Stats.equipment_from_inventory([equipped(@sword, @right_hand)]),
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}},
        riding: true
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.passive_atk == 0
      assert result.combat_stats.atk == 0
    end
  end

  describe "mode-specific MATK and MDEF" do
    defp caster(base_stats, base_level) do
      %Stats{
        base_stats: base_stats,
        progression: %{base_level: base_level, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }
    end

    test "status MATK follows the active mode's formula" do
      stats =
        caster(%{str: 0, agi: 0, vit: 0, int: 40, dex: 30, luk: 30}, 80)

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.matk == mode_value(96, 104)
    end

    test "without a MATK weapon the band contains only status MATK" do
      stats = caster(%{str: 0, agi: 0, vit: 0, int: 40, dex: 30, luk: 30}, 80)

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.matk_min == mode_value(96, 65)
      assert result.combat_stats.matk_max == mode_value(96, 104)
      assert result.combat_stats.matk == result.combat_stats.matk_max
    end

    test "a flat MATK bonus (cards/armor enchant) raises both matk_min and matk_max" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 40, dex: 30, luk: 30},
        progression: %{base_level: 80, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{matk: 30}, status_effects: %{matk: 20}, job_bonuses: %{}}
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.matk_min == mode_value(146, 115)
      assert result.combat_stats.matk_max == mode_value(146, 154)
      assert result.combat_stats.matk == result.combat_stats.matk_max
    end

    test "soft MDEF follows the active mode's formula" do
      stats =
        caster(%{str: 0, agi: 0, vit: 20, int: 40, dex: 30, luk: 0}, 80)

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.soft_mdef == mode_value(70, 50)
    end

    test "hard MDEF is 0 without gear or status" do
      stats =
        caster(%{str: 0, agi: 0, vit: 20, int: 40, dex: 30, luk: 0}, 80)

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.mdef == 0
    end

    test "hard MDEF sums status and equipment modifiers" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{mdef: 5}, status_effects: %{mdef: 3}, job_bonuses: %{}}
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.mdef == 8
    end
  end

  describe "derived combat stats (patk/smatk/res/mres/hplus/crate)" do
    @tag game_mode: :renewal
    test "sums status and equipment modifiers into each slot" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{
          equipment: %{patk: 30, smatk: 30, res: 30, mres: 30, hplus: 30, crit_rate: 30},
          status_effects: %{patk: 20, smatk: 20, res: 20, mres: 20, hplus: 20, crit_rate: 20},
          job_bonuses: %{}
        }
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.patk == 50
      assert result.combat_stats.smatk == 50
      assert result.combat_stats.res == 50
      assert result.combat_stats.mres == 50
      assert result.combat_stats.hplus == 50
      assert result.combat_stats.crate == 50
    end

    test "defaults to 0 with no modifiers" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.patk == 0
      assert result.combat_stats.smatk == 0
      assert result.combat_stats.res == 0
      assert result.combat_stats.mres == 0
      assert result.combat_stats.hplus == 0
      assert result.combat_stats.crate == 0
    end

    @tag game_mode: :renewal
    test "clamps above 32767 down to 32767" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{
          equipment: %{patk: 20_000, res: 20_000},
          status_effects: %{patk: 20_000, res: 20_000},
          job_bonuses: %{}
        }
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.patk == 32_767
      assert result.combat_stats.res == 32_767
    end

    test "clamps negative values up to 0" do
      stats = %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{
          equipment: %{},
          status_effects: %{mres: -50},
          job_bonuses: %{}
        }
      }

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.mres == 0
    end
  end

  describe "trait-stat derivation (SP-B, formula rows 1-11)" do
    @describetag game_mode: :renewal
    defp trait_stats(base_stats) do
      %Stats{
        base_stats: base_stats,
        progression: %{base_level: 0, job_level: 0, learned_skills: %{}},
        derived_stats: %{max_hp: 1, max_sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}, passive: %{}}
      }
    end

    @zero %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0}

    test "row 1: POW 10 raises base ATK by 50 and P.Atk by 3" do
      result = @zero |> Map.put(:pow, 10) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert result.combat_stats.atk == 50
      assert result.combat_stats.patk == 3
    end

    test "row 2: SPL 7 raises base MATK by 35 and S.MAtk by 2" do
      result = @zero |> Map.put(:spl, 7) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert result.combat_stats.matk == 35
      assert result.combat_stats.smatk == 2
    end

    test "rows 3-6: CON 7 raises P.Atk/S.MAtk by 1 and HIT/FLEE by 14" do
      result = @zero |> Map.put(:con, 7) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert result.combat_stats.patk == 1
      assert result.combat_stats.smatk == 1
      assert result.combat_stats.hit == 189
      assert result.combat_stats.flee == 114
    end

    test "row 7: STA 10 gives Res 25 (div truncates before *5)" do
      result = @zero |> Map.put(:sta, 10) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert result.combat_stats.res == 25
    end

    test "row 7: STA 12 gives Res 32" do
      result = @zero |> Map.put(:sta, 12) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert result.combat_stats.res == 32
    end

    test "row 8: WIS 10 gives MRes 25" do
      result = @zero |> Map.put(:wis, 10) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert result.combat_stats.mres == 25
    end

    test "rows 9-10: CRT 10 gives HPlus 10 and CRate 3" do
      result = @zero |> Map.put(:crt, 10) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert result.combat_stats.hplus == 10
      assert result.combat_stats.crate == 3
    end

    test "critical damage equipment modifier adds to CRate after the trait contribution" do
      stats =
        @zero
        |> Map.put(:crt, 10)
        |> trait_stats()
        |> Map.update!(:modifiers, &%{&1 | equipment: %{crit_rate: 20}})

      result = Calculator.calculate_combat_stats(stats)

      assert result.combat_stats.crate == 23
    end
  end

  describe "trait-independent critical" do
    test "row 11: CRT never feeds the ordinary critical stat" do
      base = %{@zero | luk: 30}
      no_crt = base |> trait_stats() |> Calculator.calculate_combat_stats()

      high_crt =
        base |> Map.put(:crt, 100) |> trait_stats() |> Calculator.calculate_combat_stats()

      assert high_crt.combat_stats.critical_rate == no_crt.combat_stats.critical_rate
      assert high_crt.combat_stats.critical == no_crt.combat_stats.critical
    end
  end

  describe "equipment reductions" do
    test "worn items carry card slots and the equip location bitmask" do
      character = %Character{
        id: 1,
        name: "Forger",
        account_id: 1,
        last_map: "prontera",
        last_x: 100,
        last_y: 100,
        class: 0,
        base_level: 1,
        job_level: 1,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        hp: 40,
        sp: 11
      }

      item = %InventoryItem{
        id: 77,
        nameid: @sword,
        amount: 1,
        equip: @right_hand,
        identify: 1,
        refine: 7,
        card0: 255,
        card1: 1_282,
        card2: 3,
        card3: 4
      }

      player = PlayerState.new(character)
      stats = EquipmentFold.apply_equipment_modifiers(player.stats, [item])

      # Forged metadata lives on `worn_items`, the stat/bonus reduction. `equip`
      # is carried alongside so a consumer can tell which slot an entry came
      # from without a second reduction.
      assert [
               %{
                 id: 77,
                 nameid: @sword,
                 refine: 7,
                 equip: @right_hand,
                 card0: 255,
                 card1: 1_282,
                 card2: 3,
                 card3: 4
               }
             ] = stats.worn_items

      # `Equipment` stays a bare nameid-per-location lookup: it resolves looks
      # and weapon type, and deliberately carries no item metadata.
      assert stats.equipment.right_hand == @sword
    end
  end

  describe "equipment_from_inventory/1" do
    test "places each equipped item's nameid at its worn location" do
      equipment =
        Stats.equipment_from_inventory([
          equipped(@sword, @right_hand),
          equipped(@guard, @left_hand),
          equipped(@cotton_shirt, @armor_pos)
        ])

      assert %Equipment{
               right_hand: @sword,
               left_hand: @guard,
               armor: @cotton_shirt
             } = equipment
    end

    test "a two-handed weapon occupies both hand slots" do
      equipment = Stats.equipment_from_inventory([equipped(@bow, @both_hand)])

      assert %Equipment{right_hand: @bow, left_hand: @bow} = equipment
    end

    test "an empty inventory yields an empty Equipment" do
      assert %Equipment{right_hand: nil, left_hand: nil, armor: nil} =
               Stats.equipment_from_inventory([])
    end

    test "accepts an index-keyed inventory map" do
      equipment = Stats.equipment_from_inventory(%{3 => equipped(@sword, @right_hand)})

      assert %Equipment{right_hand: @sword} = equipment
    end
  end

  describe "weapon_type/1 and shield?/1" do
    test "weapon_type resolves the right-hand item's subtype" do
      equipment = Stats.equipment_from_inventory([equipped(@sword, @right_hand)])
      assert Stats.weapon_type(equipment) == :one_handed_sword
    end

    test "weapon_type is :fist when bare-handed" do
      assert Stats.weapon_type(%Equipment{}) == :fist
    end

    test "shield? is true for a non-weapon left-hand item" do
      equipment = Stats.equipment_from_inventory([equipped(@guard, @left_hand)])
      assert Stats.shield?(equipment) == true
    end

    test "shield? is false for a two-handed weapon in the left hand" do
      equipment = Stats.equipment_from_inventory([equipped(@bow, @both_hand)])
      assert Stats.shield?(equipment) == false
    end

    test "shield? is false when nothing is in the left hand" do
      assert Stats.shield?(%Equipment{}) == false
    end
  end

  describe "attack_range/1" do
    test "is the equipped weapon's own reach when no passive widens it" do
      equipment = Stats.equipment_from_inventory([equipped(@bow, @both_hand)])

      assert Stats.attack_range(%Stats{equipment: equipment}) ==
               Stats.attack_range(%Stats{equipment: equipment, modifiers: %Modifiers{}})

      assert Stats.attack_range(%Stats{equipment: %Equipment{}}) == 1
    end

    test "adds the passive attack-range bonus to the weapon's reach" do
      equipment = Stats.equipment_from_inventory([equipped(@bow, @both_hand)])
      bare = Stats.attack_range(%Stats{equipment: equipment})

      stats = %Stats{equipment: equipment, modifiers: %Modifiers{passive: %{range: 4}}}

      assert Stats.attack_range(stats) == bare + 4
    end

    test "an unarmed reach of one cell still gains the passive bonus" do
      stats = %Stats{equipment: %Equipment{}, modifiers: %Modifiers{passive: %{range: 4}}}

      assert Stats.attack_range(stats) == 5
    end
  end

  describe "validate_shield/1 and shield_stats/2" do
    test "validate_shield is :ok with a shield equipped" do
      equipment = Stats.equipment_from_inventory([equipped(@guard, @left_hand)])
      assert Stats.validate_shield(equipment) == :ok
    end

    test "validate_shield errors with no shield" do
      assert Stats.validate_shield(%Equipment{}) == {:error, :requires_shield}
    end

    test "validate_shield errors when the left hand holds a two-handed weapon" do
      equipment = Stats.equipment_from_inventory([equipped(@bow, @both_hand)])
      assert Stats.validate_shield(equipment) == {:error, :requires_shield}
    end

    test "shield_stats returns the item-DB weight and the equipped row's refine" do
      row = refined(@guard, @left_hand, 7)
      equipment = Stats.equipment_from_inventory([row])

      # Guard (id 2101) weighs 300 raw units in the item DB.
      assert Stats.shield_stats(equipment, [row]) == {300, 7}
    end

    test "shield_stats is nil when no shield is worn" do
      assert Stats.shield_stats(%Equipment{}, []) == nil
    end
  end

  describe "right_hand_weapon_stats/2" do
    test "returns equipped spear weight and instance refine" do
      row = refined(@javelin, @right_hand, 7)
      equipment = Stats.equipment_from_inventory([row])

      assert Stats.right_hand_weapon_stats(equipment, [row]) == {700, 7}
    end

    test "returns nil when bare-handed" do
      assert Stats.right_hand_weapon_stats(%Equipment{}, []) == nil
    end
  end

  describe "calculate_stats/3 with equipped items" do
    defp swordman(equipment_struct, modifier_equipment) do
      %Stats{
        base_stats: %{str: 0, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
        progression: %{
          base_level: 1,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        current_state: %{hp: 1, sp: 1},
        equipment: equipment_struct,
        modifiers: %{equipment: modifier_equipment, status_effects: %{}, job_bonuses: %{}}
      }
    end

    test "equipping the Sword (atk 25) raises combat atk by 25 and publishes its right hand" do
      sword = equipped(@sword, @right_hand)

      bare = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [])
      armed = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [sword])

      assert armed.combat_stats.atk == bare.combat_stats.atk + 25
      assert Stats.weapon_type(armed.equipment) == :one_handed_sword

      assert armed.right_hand == %WeaponHand{
               weapon_level: 1,
               item_id: @sword,
               subtype: :one_handed_sword,
               element: :neutral,
               base_atk: 25,
               refine_atk: 0,
               overrefine_band: 0,
               slot: :right_hand
             }

      assert armed.left_hand == nil
    end

    test "a left-only dagger publishes only its left hand without changing aggregate ATK" do
      armed =
        Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [
          equipped(@knife, @left_hand)
        ])

      assert armed.combat_stats.atk == 17
      assert armed.right_hand == nil

      assert %WeaponHand{
               item_id: @knife,
               subtype: :dagger,
               base_atk: 17,
               slot: :left_hand
             } = armed.left_hand
    end

    test "dual weapons keep base, refine, overrefine, and element local to each hand" do
      right = %ItemDefinition{
        id: 90_301,
        aegis_name: "right_dagger",
        name: "Right Dagger",
        type: :weapon,
        subtype: :dagger,
        weapon_level: 4,
        attack: 40,
        attack_element: :fire
      }

      left = %ItemDefinition{
        id: 90_302,
        aegis_name: "left_dagger",
        name: "Left Dagger",
        type: :weapon,
        subtype: :dagger,
        weapon_level: 3,
        attack: 17,
        attack_element: :wind
      }

      stub(ItemManagement, :get_item_by_id, fn
        90_301 -> {:ok, right}
        90_302 -> {:ok, left}
      end)

      stub(RefineDatabase, :level_info, fn
        :weapon, 4, 7 -> Factory.build(:refine_level, bonus: 500, randombonus_max: 200)
        :weapon, 3, 8 -> Factory.build(:refine_level, bonus: 900, randombonus_max: 400)
      end)

      armed =
        swordman(%Equipment{}, %{})
        |> EquipmentFold.apply_equipment_modifiers([
          refined(90_301, @right_hand, 7),
          refined(90_302, @left_hand, 8)
        ])
        |> Calculator.calculate_combat_stats()

      assert armed.combat_stats.atk == 71

      assert armed.right_hand == %WeaponHand{
               weapon_level: 4,
               item_id: 90_301,
               subtype: :dagger,
               element: :fire,
               base_atk: 40,
               refine_atk: 5,
               overrefine_band: 2,
               slot: :right_hand
             }

      assert armed.left_hand == %WeaponHand{
               weapon_level: 3,
               item_id: 90_302,
               subtype: :dagger,
               element: :wind,
               base_atk: 17,
               refine_atk: 9,
               overrefine_band: 4,
               slot: :left_hand
             }
    end

    test "bAtk raises its hand's weapon ATK, never the equipment ATK" do
      right = %ItemDefinition{
        id: 90_311,
        aegis_name: "right_dagger",
        name: "Right Dagger",
        type: :weapon,
        subtype: :dagger,
        weapon_level: 4,
        attack: 40
      }

      left = %ItemDefinition{
        id: 90_312,
        aegis_name: "left_dagger",
        name: "Left Dagger",
        type: :weapon,
        subtype: :dagger,
        weapon_level: 3,
        attack: 17,
        on_equip: [{:bonus, :weapon_atk, 5}]
      }

      armor =
        scripted_item(90_313, on_equip: [{:bonus, :weapon_atk, 10}, {:bonus, :atk, 3}])

      stub(ItemManagement, :get_item_by_id, fn
        90_311 -> {:ok, right}
        90_312 -> {:ok, left}
        90_313 -> {:ok, armor}
      end)

      armed =
        with_equipped_items([
          equipped(90_311, @right_hand),
          equipped(90_312, @left_hand),
          equipped(90_313, @armor_pos)
        ])

      assert %WeaponHand{base_atk: 50, bonus_atk: 10} = armed.right_hand
      assert %WeaponHand{base_atk: 22, bonus_atk: 5} = armed.left_hand
      assert armed.combat_stats.physical_attack.flat_atk == 3
      assert armed.combat_stats.atk == 40 + 17 + 3 + 15
    end

    test "bAtk on bare hands is the right hand's weapon ATK; a shield's own bAtk adds none" do
      armor = scripted_item(90_314, on_equip: [{:bonus, :weapon_atk, 10}])
      shield = scripted_item(90_315, type: :armor, on_equip: [{:bonus, :weapon_atk, 7}])

      stub(ItemManagement, :get_item_by_id, fn
        90_314 -> {:ok, armor}
        90_315 -> {:ok, shield}
      end)

      bare = with_equipped_items([equipped(90_314, @armor_pos), equipped(90_315, @left_hand)])

      assert bare.right_hand == nil
      assert bare.combat_stats.physical_attack.bare_right_atk == 10
      assert bare.combat_stats.physical_attack.bare_left_atk == 0
      assert bare.combat_stats.physical_attack.flat_atk == 0
    end

    test "a negative bAtk floors the hand's weapon ATK at zero" do
      armor = scripted_item(90_316, on_equip: [{:bonus, :weapon_atk, -50}])

      stub(ItemManagement, :get_item_by_id, fn
        90_316 -> {:ok, armor}
        id -> call_original(ItemManagement, :get_item_by_id, [id])
      end)

      armed = with_equipped_items([equipped(@sword, @right_hand), equipped(90_316, @armor_pos)])

      assert %WeaponHand{base_atk: 0, bonus_atk: -25} = armed.right_hand
      assert armed.combat_stats.physical_attack.flat_atk == 0
    end

    test "removing the weapon reverts the atk bonus and weapon type" do
      sword = equipped(@sword, @right_hand)

      armed = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [sword])
      reverted = Calculator.calculate_stats(armed, nil, [])

      assert reverted.combat_stats.atk == 0
      assert Stats.weapon_type(reverted.equipment) == :fist
    end

    test "a Katar doubles final CRIT until it is removed" do
      base =
        swordman(%Equipment{}, %{})
        |> put_in([Access.key!(:base_stats), Access.key!(:luk)], 30)
        |> put_in([Access.key!(:modifiers), Access.key!(:status_effects)], %{
          critical: 2,
          critical_rate: 50
        })

      bare =
        base |> EquipmentFold.apply_equipment_modifiers([]) |> Calculator.calculate_combat_stats()

      armed =
        base
        |> EquipmentFold.apply_equipment_modifiers([equipped(1250, @both_hand)])
        |> Calculator.calculate_combat_stats()

      reverted =
        armed
        |> EquipmentFold.apply_equipment_modifiers([])
        |> Calculator.calculate_combat_stats()

      assert bare.combat_stats.critical_rate == mode_value(180, 195)
      assert armed.combat_stats.critical_rate == mode_value(360, 390)
      assert bare.combat_stats.critical == mode_value(18, 19)
      assert armed.combat_stats.critical == mode_value(36, 39)
      assert armed.right_hand.subtype == :katar
      assert armed.left_hand == nil
      assert reverted.combat_stats.critical == bare.combat_stats.critical
      assert reverted.right_hand == nil
    end

    test "a known armor's defense adds to combat def" do
      armor = equipped(@cotton_shirt, @armor_pos)

      bare = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [])
      armored = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [armor])

      assert armored.combat_stats.def == bare.combat_stats.def + mode_value(10, 1)
    end

    test "nil equipped_items leaves equipment and modifiers untouched" do
      preset = Stats.equipment_from_inventory([equipped(@sword, @right_hand)])
      result = Calculator.calculate_stats(swordman(preset, %{atk: 99}), nil, nil)

      assert result.equipment == preset
      assert result.modifiers.equipment == %{atk: 99}
    end

    test "a level-up recompute refolds level-gated on_equip programs from the worn cache" do
      gated = %ItemDefinition{
        id: 90_120,
        aegis_name: "test_level_gated",
        name: "Level Gated",
        on_equip: [
          {:bonus, :atk, {:div, :base_level, 10}},
          {:if, {:>, :base_level, 99}, [{:bonus, :atk_rate, 10}], []}
        ]
      }

      stub(ItemManagement, :get_item_by_id, fn 90_120 -> {:ok, gated} end)

      worn =
        Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [
          equipped(90_120, @armor_pos)
        ])

      assert worn.modifiers.equipment.atk == 0
      refute Map.has_key?(worn.modifiers.equipment, :atk_rate)

      leveled =
        %{worn | progression: %{worn.progression | base_level: 100}}
        |> Calculator.calculate_stats()

      assert leveled.modifiers.equipment.atk == 10
      assert leveled.modifiers.equipment.atk_rate == 10
    end

    test "an on_equip skill grant fills granted_skills and stays out of the numeric bonus map" do
      granting = %ItemDefinition{
        id: 90_121,
        aegis_name: "test_skill_grant",
        name: "Skill Granter",
        on_equip: [
          {:grant_skill, 28, 3},
          {:bonus, :heal_power, {:skill_lv, 5}}
        ]
      }

      stub(ItemManagement, :get_item_by_id, fn 90_121 -> {:ok, granting} end)

      base = swordman(%Equipment{}, %{})
      base = %{base | progression: %{base.progression | learned_skills: %{5 => 2}}}

      result = Calculator.calculate_stats(base, nil, [equipped(90_121, @armor_pos)])

      assert result.granted_skills == %{28 => 3}
      # getskilllv(5) reads the wearer's learned level (2) into the numeric bonus
      assert result.modifiers.equipment.heal_power == 2
      # the granted-skill channel is partitioned out of the numeric bonus map
      refute Map.has_key?(result.modifiers.equipment, {:granted_skill, 28})
    end

    test "the ammunition slot's script adds no non-critical or short-attack rate while other sources still do" do
      ammunition = %ItemDefinition{
        id: 90_122,
        aegis_name: "test_noncrit_arrow",
        name: "Non-Critical Arrow",
        on_equip: [{:bonus, :non_crit_atk_rate, 10}, {:bonus, :short_atk_rate, 5}]
      }

      armor = %ItemDefinition{
        id: 90_123,
        aegis_name: "test_noncrit_armor",
        name: "Non-Critical Armor",
        on_equip: [{:bonus, :non_crit_atk_rate, 15}]
      }

      stub(ItemManagement, :get_item_by_id, fn
        90_122 -> {:ok, ammunition}
        90_123 -> {:ok, armor}
      end)

      result =
        Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [
          equipped(90_122, 0x008000),
          equipped(90_123, @armor_pos)
        ])

      assert result.modifiers.equipment.non_crit_atk_rate == 15
      refute Map.has_key?(result.modifiers.equipment, :short_atk_rate)
    end

    test "weapon card bonuses land in the hand, shield or arrow destination their slot routes to" do
      card_bonuses = [
        {:bonus, {:addrace, :brute}, 1},
        {:bonus, {:add_damage_class, 1_002}, 10},
        {:bonus, {:addrace2, :goblin}, 100},
        {:bonus, {:subele, :fire}, 1_000},
        {:bonus, :short_atk_rate, 10_000}
      ]

      item = fn id, fields ->
        struct!(
          ItemDefinition,
          [id: id, aegis_name: "test_slot_#{id}", name: "Slot #{id}"] ++ fields
        )
      end

      defs = %{
        90_131 =>
          item.(90_131, type: :weapon, subtype: :dagger, slots: 1, on_equip: card_bonuses),
        90_133 => item.(90_133, type: :armor, slots: 1, on_equip: card_bonuses),
        90_134 => item.(90_134, type: :ammo, on_equip: card_bonuses),
        90_135 => item.(90_135, type: :card, on_equip: card_bonuses)
      }

      stub(ItemManagement, :get_item_by_id, &Map.fetch(defs, &1))
      carded = fn nameid, equip -> %{equipped(nameid, equip) | card0: 90_135} end

      equipment = fn rows ->
        Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, rows).modifiers.equipment
      end

      right = equipment.([carded.(90_131, @right_hand)])
      assert right[{:addrace, :brute}] == 2
      assert right[{:add_damage_class, 1_002}] == 20
      assert right[{:addrace2, :goblin}] == 200

      left = equipment.([carded.(90_131, @left_hand)])
      assert left[{:left_addrace, :brute}] == 2
      assert left[{:left_add_damage_class, 1_002}] == 20
      assert left[{:addrace2, :goblin}] == 200
      assert left[{:subele, :fire}] == 2_000
      refute Map.has_key?(left, {:addrace, :brute})

      shield = equipment.([carded.(90_133, @left_hand)])
      assert shield[{:addrace, :brute}] == 1
      assert shield[{:left_addrace, :brute}] == 1
      assert shield[{:left_add_damage_class, 1_002}] == 20

      arrow = equipment.([equipped(90_134, @ammo_pos)])
      assert arrow[{:arrow_addrace, :brute}] == 1
      assert arrow[{:left_add_damage_class, 1_002}] == 10
      assert arrow[{:left_addrace2, :goblin}] == 100
      refute Map.has_key?(arrow, {:subele, :fire})
      refute Map.has_key?(arrow, :short_atk_rate)
    end

    test "random option scripts run after the cards with their own values, in the item's hand" do
      options = %{
        3 => %Option{id: 3, name: "STR", program: [{:bonus, :str, {:random_option, :value}}]},
        5 => %Option{
          id: 5,
          name: "RACE",
          program: [{:bonus, {:addrace, :brute}, {:random_option, :param}}]
        },
        6 => %Option{id: 6, name: "ELE", program: [{:set, :atk_ele, :water}]},
        7 => %Option{id: 7, name: "UNSUPPORTED", program: nil}
      }

      stub(RandomOptions, :option, &Map.fetch(options, &1))

      item = fn id, fields ->
        struct!(ItemDefinition, [id: id, aegis_name: "opt_#{id}", name: "Opt #{id}"] ++ fields)
      end

      defs = %{
        90_141 => item.(90_141, type: :weapon, subtype: :dagger, slots: 1),
        90_142 => item.(90_142, type: :ammo),
        90_143 => item.(90_143, type: :card, on_equip: [{:set, :atk_ele, :fire}])
      }

      stub(ItemManagement, :get_item_by_id, &Map.fetch(defs, &1))

      worn = fn nameid, equip, options ->
        %{equipped(nameid, equip) | card0: 90_143, random_options: options}
      end

      equipment = fn rows ->
        Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, rows).modifiers.equipment
      end

      right =
        equipment.([
          worn.(90_141, @right_hand, [
            %{id: 3, value: 5, param: 0},
            %{id: 0, value: 9, param: 0},
            %{id: 3, value: 2, param: 0},
            %{id: 6, value: 0, param: 0},
            %{id: 7, value: 1, param: 0}
          ])
        ])

      assert right[:str] == 7
      assert right[:atk_ele] == :water

      left = equipment.([worn.(90_141, @left_hand, [%{id: 5, value: 0, param: 4}])])
      assert left[{:left_addrace, :brute}] == 4
      refute Map.has_key?(left, {:addrace, :brute})

      arrow =
        equipment.([
          %{equipped(90_142, @ammo_pos) | random_options: [%{id: 3, value: 9, param: 0}]}
        ])

      refute Map.has_key?(arrow, :str)
    end

    test "only an item's own VIT and INT give a point of max HP and SP, not its card's or option's" do
      stub(RandomOptions, :option, fn id ->
        stat = %{3 => :vit, 4 => :int}[id]
        program = [{:bonus, stat, {:random_option, :value}}]
        {:ok, %Option{id: id, name: "STAT", program: program}}
      end)

      item = fn id, fields ->
        struct!(ItemDefinition, [id: id, aegis_name: "hp_#{id}", name: "Hp #{id}"] ++ fields)
      end

      defs = %{
        90_153 => item.(90_153, type: :armor, slots: 1, on_equip: [{:bonus, :all_stats, 10}]),
        90_154 => item.(90_154, type: :card, on_equip: [{:bonus, :all_stats, 20}])
      }

      stub(ItemManagement, :get_item_by_id, &Map.fetch(defs, &1))

      row = %{
        equipped(90_153, @armor_pos)
        | card0: 90_154,
          random_options: [%{id: 3, value: 30, param: 0}, %{id: 4, value: 30, param: 0}]
      }

      stats = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [row])

      # A level 1 Novice has 40 HP and 11 SP; all 60 points raise them by 1% each.
      assert stats.derived_stats.max_hp == trunc(40 * 1.6 + 10)
      assert stats.derived_stats.max_sp == trunc(11 * 1.6 + 10)
    end

    test "on a map that restricts them, an item's own script, its card and its options do not run" do
      stub(RandomOptions, :option, fn 3 ->
        {:ok, %Option{id: 3, name: "STR", program: [{:bonus, :str, {:random_option, :value}}]}}
      end)

      item = fn id, fields ->
        struct!(ItemDefinition, [id: id, aegis_name: "ne_#{id}", name: "Ne #{id}"] ++ fields)
      end

      defs = %{
        90_151 =>
          item.(90_151, type: :armor, slots: 1, defense: 7, on_equip: [{:bonus, :agi, 1}]),
        90_152 => item.(90_152, type: :card, on_equip: [{:bonus, :vit, 2}])
      }

      stub(ItemManagement, :get_item_by_id, &Map.fetch(defs, &1))

      row = %{
        equipped(90_151, @armor_pos)
        | card0: 90_152,
          random_options: [%{id: 3, value: 4, param: 0}]
      }

      equipment = fn restricted_id ->
        stub(NoEquip, :restricted?, fn id, map -> map == "gvg_map" and id == restricted_id end)
        stats = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, [row], "gvg_map")
        Map.take(stats.modifiers.equipment, [:agi, :vit, :str, :def])
      end

      assert equipment.(nil) == %{agi: 1, vit: 2, str: 4, def: 7}
      assert equipment.(90_151) == %{vit: 2, def: 7}
      assert equipment.(90_152) == %{agi: 1, str: 4, def: 7}
    end

    test "a worn script's effects follow the current map, its put-on script the map it was put on" do
      armor = %ItemDefinition{
        id: 90_161,
        aegis_name: "ne_status",
        name: "Ne Status",
        type: :armor,
        on_equip: [{:bonus, :agi, 1}, {:status_start, :sc_endure, 10_000, 1}],
        on_put_on: [{:status_start, :sc_summer, :infinite, 0}]
      }

      stub(ItemManagement, :get_item_by_id, fn 90_161 -> {:ok, armor} end)
      stub(NoEquip, :restricted?, fn 90_161, map -> map == "gvg_map" end)
      row = %{equipped(90_161, @armor_pos) | id: 7}

      fold = fn stats, rows, map ->
        Calculator.calculate_stats(%{stats | script_effects: []}, nil, rows, map)
      end

      worn_free = fold.(swordman(%Equipment{}, %{}), [row], "prontera")
      assert worn_free.script_effects == [{:status_start, :sc_endure, 10_000, 1}]

      moved = fold.(worn_free, nil, "gvg_map")
      assert moved.script_effects == []
      refute Map.has_key?(moved.modifiers.equipment, :agi)

      assert EquipmentFold.put_on_effects(moved, 7, %{}) == [
               {:status_start, :sc_summer, :infinite, 0}
             ]

      worn_restricted = fold.(swordman(%Equipment{}, %{}), [row], "gvg_map")
      back = fold.(worn_restricted, nil, "prontera")

      assert back.script_effects == [{:status_start, :sc_endure, 10_000, 1}]
      assert back.modifiers.equipment[:agi] == 1
      assert EquipmentFold.put_on_effects(back, 7, %{}) == []

      refined = fold.(worn_restricted, [%{row | refine: 1}], "prontera")

      assert EquipmentFold.put_on_effects(refined, 7, %{}) == [
               {:status_start, :sc_summer, :infinite, 0}
             ]
    end

    test "Soul Staff contributes its mode-specific MATK band" do
      staff = equipped(@soul_staff, @both_hand)
      base = swordman(%Equipment{}, %{})
      mage = %{base | progression: %{base.progression | job_id: 2, base_level: 73}}

      bare = Calculator.calculate_stats(mage, nil, [])
      staffed = Calculator.calculate_stats(mage, nil, [staff])

      assert bare.combat_stats.matk_min == bare.combat_stats.matk_max

      assert staffed.right_hand.item_id == @soul_staff
      assert staffed.combat_stats.matk_min == bare.combat_stats.matk_min + mode_value(147, 5)
      assert staffed.combat_stats.matk_max == bare.combat_stats.matk_max + mode_value(267, 6)
      assert staffed.combat_stats.matk_min < staffed.combat_stats.matk_max
      assert staffed.combat_stats.matk == staffed.combat_stats.matk_max
    end

    test "patk/smatk/res/mres accumulate across equipped items into combat stats" do
      item_a = %ItemDefinition{
        id: 90_001,
        aegis_name: "test_derived_a",
        name: "Test A",
        on_equip: [
          {:bonus, :patk, 5},
          {:bonus, :smatk, 2},
          {:bonus, :res, 4},
          {:bonus, :mres, 1}
        ]
      }

      item_b = %ItemDefinition{
        id: 90_002,
        aegis_name: "test_derived_b",
        name: "Test B",
        on_equip: [
          {:bonus, :patk, 3},
          {:bonus, :smatk, 6},
          {:bonus, :res, 9},
          {:bonus, :mres, 7}
        ]
      }

      stub(ItemManagement, :get_item_by_id, fn
        90_001 -> {:ok, item_a}
        90_002 -> {:ok, item_b}
      end)

      equipped_items = [equipped(90_001, @right_hand), equipped(90_002, @left_hand)]

      result = Calculator.calculate_stats(swordman(%Equipment{}, %{}), nil, equipped_items)

      assert result.modifiers.equipment.patk == 8
      assert result.modifiers.equipment.smatk == 8
      assert result.modifiers.equipment.res == 13
      assert result.modifiers.equipment.mres == 8

      assert result.combat_stats.patk == mode_value(8, 0)
      assert result.combat_stats.smatk == mode_value(8, 0)
      assert result.combat_stats.res == mode_value(13, 0)
      assert result.combat_stats.mres == mode_value(8, 0)
    end
  end

  describe "equipment refine bonuses" do
    # Goes through apply_equipment_modifiers + calculate_combat_stats directly
    # (skipping calculate_derived_stats/ASPD, which needs a real job/weapon
    # ASPD table entry irrelevant to refine bonuses, e.g. novice+bow has none).
    defp with_equipped(item) do
      swordman(%Equipment{}, %{})
      |> EquipmentFold.apply_equipment_modifiers([item])
      |> Calculator.calculate_combat_stats()
    end

    test "a refined weapon adds bonus/100 atk and randombonus_max/100 overrefine band" do
      weapon = %ItemDefinition{
        id: 90_101,
        aegis_name: "test_weapon",
        name: "Test Weapon",
        type: :weapon,
        subtype: :one_handed_sword,
        weapon_level: 4,
        attack: 10
      }

      stub(ItemManagement, :get_item_by_id, fn 90_101 -> {:ok, weapon} end)

      stub(RefineDatabase, :level_info, fn :weapon, 4, 7 ->
        Factory.build(:refine_level, bonus: 700, randombonus_max: 300)
      end)

      item = refined(90_101, @right_hand, 7)
      result = with_equipped(item)

      # rAthena status.cpp:3956: atk2 += bonus/100 = 700/100 = 7, on top of the flat 10.
      assert result.combat_stats.atk == 10 + 7
      # randombonus_max/100 = 300/100 = 3.
      assert result.combat_stats.overrefine_band == 3
      # Non-bow refine MATK lands in both ends of the wmatk band.
      assert result.modifiers.equipment.wmatk_min == 7
      assert result.modifiers.equipment.wmatk_max == 7
    end

    test "a bow's refine adds atk but not matk" do
      bow = %ItemDefinition{
        id: 90_102,
        aegis_name: "test_bow",
        name: "Test Bow",
        type: :weapon,
        subtype: :bow,
        weapon_level: 4
      }

      stub(ItemManagement, :get_item_by_id, fn 90_102 -> {:ok, bow} end)

      stub(RefineDatabase, :level_info, fn :weapon, 4, 5 ->
        Factory.build(:refine_level, bonus: 500)
      end)

      item = refined(90_102, @both_hand, 5)
      result = with_equipped(item)

      assert result.combat_stats.atk == 5
      assert result.modifiers.equipment.wmatk_min == 0
      assert result.modifiers.equipment.wmatk_max == 0
    end

    test "a refined armor adds (bonus+50)/100 def" do
      armor = %ItemDefinition{
        id: 90_103,
        aegis_name: "test_armor",
        name: "Test Armor",
        type: :armor,
        armor_level: 4,
        defense: 5
      }

      stub(ItemManagement, :get_item_by_id, fn 90_103 -> {:ok, armor} end)

      stub(RefineDatabase, :level_info, fn :armor, 4, 3 ->
        Factory.build(:refine_level, bonus: 250)
      end)

      item = refined(90_103, @armor_pos, 3)
      result = with_equipped(item)

      # (refine_def + 50) / 100 = (250 + 50) / 100 = 3, on top of the flat 5.
      assert result.combat_stats.def == 5 + 3
      assert result.combat_stats.res == 0
      assert result.combat_stats.mres == 0
    end

    @tag game_mode: :pre_renewal
    test "classic has no weapon-level-5 or armor-level-2 refinement data" do
      assert RefineDatabase.level_info(:weapon, 5, 10) == nil
      assert RefineDatabase.level_info(:armor, 2, 10) == nil
    end

    @tag game_mode: :renewal
    test "a wlv5 weapon's refine grants patk/smatk riders" do
      wlv5 = %ItemDefinition{
        id: 90_104,
        aegis_name: "test_wlv5",
        name: "Test Wlv5",
        type: :weapon,
        subtype: :one_handed_sword,
        weapon_level: 5
      }

      stub(ItemManagement, :get_item_by_id, fn 90_104 -> {:ok, wlv5} end)
      stub(RefineDatabase, :level_info, fn :weapon, 5, 10 -> Factory.build(:refine_level) end)

      item = refined(90_104, @right_hand, 10)
      result = with_equipped(item)

      assert result.combat_stats.patk == 20
      assert result.combat_stats.smatk == 20
    end

    test "a non-wlv5 weapon's refine grants no patk/smatk rider" do
      wlv4 = %ItemDefinition{
        id: 90_108,
        aegis_name: "test_wlv4",
        name: "Test Wlv4",
        type: :weapon,
        subtype: :one_handed_sword,
        weapon_level: 4
      }

      stub(ItemManagement, :get_item_by_id, fn 90_108 -> {:ok, wlv4} end)
      stub(RefineDatabase, :level_info, fn :weapon, 4, 10 -> Factory.build(:refine_level) end)

      item = refined(90_108, @right_hand, 10)
      result = with_equipped(item)

      assert result.combat_stats.patk == 0
      assert result.combat_stats.smatk == 0
    end

    @tag game_mode: :renewal
    test "an armor-lv2 refine grants res/mres riders" do
      armor2 = %ItemDefinition{
        id: 90_105,
        aegis_name: "test_armorlv2",
        name: "Test Armor Lv2",
        type: :armor,
        armor_level: 2
      }

      stub(ItemManagement, :get_item_by_id, fn 90_105 -> {:ok, armor2} end)
      stub(RefineDatabase, :level_info, fn :armor, 2, 10 -> Factory.build(:refine_level) end)

      item = refined(90_105, @armor_pos, 10)
      result = with_equipped(item)

      assert result.combat_stats.res == 20
      assert result.combat_stats.mres == 20
    end

    test "refine == 0 adds no refine bonus" do
      weapon = %ItemDefinition{
        id: 90_106,
        aegis_name: "test_unrefined",
        name: "Test Unrefined",
        type: :weapon,
        subtype: :one_handed_sword,
        weapon_level: 4,
        attack: 10
      }

      stub(ItemManagement, :get_item_by_id, fn 90_106 -> {:ok, weapon} end)

      item = refined(90_106, @right_hand, 0)
      result = with_equipped(item)

      assert result.combat_stats.atk == 10
      assert result.combat_stats.overrefine_band == 0
    end

    test "a missing refine.yml entry adds no refine bonus" do
      weapon = %ItemDefinition{
        id: 90_107,
        aegis_name: "test_nilinfo",
        name: "Test Nil Info",
        type: :weapon,
        subtype: :one_handed_sword,
        weapon_level: 4,
        attack: 10
      }

      stub(ItemManagement, :get_item_by_id, fn 90_107 -> {:ok, weapon} end)
      stub(RefineDatabase, :level_info, fn :weapon, 4, 7 -> nil end)

      item = refined(90_107, @right_hand, 7)
      result = with_equipped(item)

      assert result.combat_stats.atk == 10
      assert result.combat_stats.overrefine_band == 0
    end
  end

  describe "on_equip script bonuses" do
    defp scripted_item(id, fields) do
      Map.merge(
        %ItemDefinition{id: id, aegis_name: "scripted_#{id}", name: "Scripted #{id}"},
        Map.new(fields)
      )
    end

    test "uses the supplied local time and character info for host programs" do
      item =
        scripted_item(90_159,
          on_equip: [
            {:if,
             {:and, {:==, {:gettime, 1}, 7}, {:string_cmp, :==, {:char_info, 0}, "Crusader"}},
             [{:bonus, :atk, 12}], []}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn 90_159 -> {:ok, item} end)

      stats = swordman(%Equipment{}, %{})
      wearer = %{character_name: "Crusader", map_name: "prontera", party_id: 0, guild_id: 0}

      matching =
        EquipmentFold.apply_equipment_modifiers(stats, [equipped(90_159, @armor_pos)], %{
          local_time: ~N[2026-09-04 13:30:07],
          character_info: wearer
        })

      non_matching =
        EquipmentFold.apply_equipment_modifiers(stats, [equipped(90_159, @armor_pos)], %{
          local_time: ~N[2026-09-04 13:30:08],
          character_info: wearer
        })

      assert matching.modifiers.equipment.atk == 12
      assert non_matching.modifiers.equipment.atk == 0
    end

    test "reuses one time and character info for cards, registrations, effects, and active programs" do
      dynamic_match = fn selector, value ->
        {:and, {:==, {:gettime, 1}, 7}, {:string_cmp, :==, {:char_info, selector}, value}}
      end

      host =
        scripted_item(90_150,
          type: :armor,
          slots: 1,
          on_equip: [
            {:if, dynamic_match.(0, "Crusader"), [{:bonus, :atk, 1}], []},
            {:autobonus,
             %{
               trigger: :attack,
               battle_flag: 0,
               primary: [
                 {:if, dynamic_match.(1, "Party"),
                  [{:bonus, :atk, 4}, {:status_start, :sc_summer, 1_000, 1}], []}
               ],
               secondary: [
                 {:if, dynamic_match.(2, "Guild"), [{:status_end, :sc_summer}], []}
               ]
             }, {:gettime, 1}, 1_000}
          ]
        )

      card =
        scripted_item(90_151,
          type: :card,
          on_equip: [
            {:if, dynamic_match.(3, "prontera"), [{:bonus, :atk, 2}], []}
          ],
          on_unequip: [
            {:if, dynamic_match.(3, "prontera"), [{:heal, {:gettime, 1}, {:gettime, 1}}], []}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_150 -> {:ok, host}
        90_151 -> {:ok, card}
      end)

      stub(PartyManager, :get, fn 7 -> {:ok, %{name: "Party"}} end)
      stub(GuildManager, :get, fn 9 -> {:ok, %{name: "Guild"}} end)
      stats = swordman(%Equipment{}, %{})

      inputs = %{
        local_time: ~N[2026-09-04 13:30:07],
        character_info: %{
          character_name: "Crusader",
          map_name: "prontera",
          party_id: 7,
          guild_id: 9
        }
      }

      row = %{equipped_row(150, 90_150, @armor_pos) | card0: 90_151}
      folded = EquipmentFold.apply_equipment_modifiers(stats, [row], inputs)
      registration = folded.equip_autobonuses[{150, 0}]

      assert folded.modifiers.equipment.atk == 3
      assert registration.rate == 7
      assert registration.secondary_effects == [{:status_end, :sc_summer}]

      assert folded.unequip_effects[{150, 0}].effects == [
               {:heal, 7, 7}
             ]

      active =
        %{folded | active_autobonuses: %{{150, 0} => 1}}
        |> EquipmentFold.apply_equipment_modifiers(nil, inputs)

      assert active.modifiers.equipment.atk == 7
    end

    test "folds a socketed card after its host without applying card static values" do
      host =
        scripted_item(90_180,
          type: :weapon,
          subtype: :one_handed_sword,
          weapon_level: 4,
          slots: 1,
          attack: 10,
          magic_attack: 20,
          defense: 3,
          on_equip: [{:set, :atk_ele, :fire}]
        )

      card =
        scripted_item(90_181,
          type: :card,
          weapon_level: 4,
          attack: 1_000,
          magic_attack: 1_000,
          defense: 1_000,
          on_equip: [{:bonus, :atk, 5}, {:bonus, :matk, 5}, {:set, :atk_ele, :wind}]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_180 -> {:ok, host}
        90_181 -> {:ok, card}
      end)

      stub(RefineDatabase, :level_info, fn :weapon, 4, 7 ->
        Factory.build(:refine_level, bonus: 700, randombonus_max: 300)
      end)

      row = %{equipped_row(40, 90_180, @right_hand, 7) | card0: 90_181}
      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])

      assert result.modifiers.equipment.atk == 22
      assert result.modifiers.equipment.def == 3
      assert result.modifiers.equipment.matk == 5
      assert result.modifiers.equipment.wmatk_min == 19
      assert result.modifiers.equipment.wmatk_max == 35
      assert result.modifiers.equipment.overrefine_band == 3
      assert result.modifiers.equipment.atk_ele == :wind
    end

    test "folds valid cards in card0 through card3 order and caps oversized slot counts" do
      host =
        scripted_item(90_169, type: :armor, slots: 99, on_equip: [{:set, :atk_ele, :neutral}])

      cards = [
        scripted_item(90_170, type: :card, on_equip: [{:set, :atk_ele, :fire}]),
        scripted_item(90_171, type: :card, on_equip: [{:set, :atk_ele, :wind}]),
        scripted_item(90_172, type: :card, on_equip: [{:set, :atk_ele, :water}]),
        scripted_item(90_173, type: :card, on_equip: [{:set, :atk_ele, :holy}])
      ]

      definitions = Map.new([host | cards], &{&1.id, &1})
      stub(ItemManagement, :get_item_by_id, &Map.fetch(definitions, &1))

      row = %{
        equipped_row(37, 90_169, @armor_pos)
        | card0: 90_170,
          card1: 90_171,
          card2: 90_172,
          card3: 90_173
      }

      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])

      assert result.modifiers.equipment.atk_ele == :holy
    end

    test "ignores zero, unknown, wrong-type, and out-of-range card IDs" do
      host = scripted_item(90_176, type: :armor, slots: 3)
      wrong_type = scripted_item(90_177, type: :etc, on_equip: [{:bonus, :atk, 100}])
      out_of_range = scripted_item(90_178, type: :card, on_equip: [{:bonus, :atk, 1_000}])

      stub(ItemManagement, :get_item_by_id, fn
        90_176 -> {:ok, host}
        90_177 -> {:ok, wrong_type}
        90_999 -> :error
        90_178 -> {:ok, out_of_range}
      end)

      row = %{
        equipped_row(39, 90_176, @armor_pos)
        | card0: 0,
          card1: 90_999,
          card2: 90_177,
          card3: 90_178
      }

      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])

      assert result.modifiers.equipment.atk == 0
      assert result.equip_autobonuses == %{}
      assert result.script_effects == []
      assert result.unequip_effects == %{}
    end

    test "card programs receive host refine and wearer inputs from only the valid worn multiset" do
      host = scripted_item(90_182, type: :armor, slots: 4)
      wrong_type = scripted_item(90_184, type: :etc)

      card =
        scripted_item(90_183,
          type: :card,
          on_equip: [
            {:if, {:equipped, [90_182, 90_183, 90_183]}, [{:bonus, :atk, 100}], []},
            {:if, {:equipped, [90_999]}, [{:bonus, :atk, 1_000}], []},
            {:if, {:equipped, [90_184]}, [{:bonus, :atk, 2_000}], []},
            {:bonus, :atk,
             {:+, :refine,
              {:+, :base_level, {:+, :job_level, {:+, {:skill_lv, 5}, {:stat, :str}}}}}},
            {:if, {:job_cmp, :==, :class, :novice}, [{:bonus, :atk, 1}], []}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_182 -> {:ok, host}
        90_183 -> {:ok, card}
        90_184 -> {:ok, wrong_type}
        90_999 -> :error
      end)

      base = %{
        swordman(%Equipment{}, %{})
        | base_stats: %{str: 11, agi: 0, vit: 0, int: 0, dex: 0, luk: 0},
          progression: %{
            swordman(%Equipment{}, %{}).progression
            | base_level: 20,
              job_level: 7,
              learned_skills: %{5 => 3}
          },
          modifiers: %Modifiers{
            equipment: %{},
            status_effects: %{},
            job_bonuses: %{str: 2}
          }
      }

      row = %{
        equipped_row(42, 90_182, @armor_pos, 4)
        | card0: 90_183,
          card1: 90_183,
          card2: 90_999,
          card3: 90_184
      }

      result = EquipmentFold.apply_equipment_modifiers(base, [row])

      assert result.modifiers.equipment.atk == 296
    end

    test "preserves every modifier destination semantic across host and duplicate cards" do
      overwrite_key = {:def_set_race_rate, :player_human}

      auto_cast = fn rate ->
        {:auto_cast, %{trigger: :attack, skill_id: 28, flag: 3, force: 0}, 1, rate}
      end

      host =
        scripted_item(90_174,
          type: :armor,
          slots: 2,
          on_equip: [
            {:bonus, :atk, 1},
            {:set, :atk_ele, :fire},
            {:bonus, overwrite_key, 100},
            {:bonus, :movement_speed, 5},
            {:bonus, :no_regen, 1},
            {:paired_choice, :get_zeny, 500, 10},
            {:grant_skill, 28, 2},
            {:status_start, :summer, :infinite, 1},
            auto_cast.(100)
          ]
        )

      card =
        scripted_item(90_175,
          type: :card,
          on_equip: [
            {:bonus, :atk, 2},
            {:set, :atk_ele, :wind},
            {:bonus, overwrite_key, 200},
            {:bonus, :movement_speed, 10},
            {:bonus, :no_regen, 2},
            {:paired_choice, :get_zeny, 100, 20},
            {:grant_skill, 28, 3},
            {:status_start, :summer, :infinite, 2},
            auto_cast.(200)
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_174 -> {:ok, host}
        90_175 -> {:ok, card}
      end)

      row = %{equipped_row(38, 90_174, @armor_pos) | card0: 90_175, card1: 90_175}
      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])

      assert result.modifiers.equipment.atk == 5
      assert result.modifiers.equipment.atk_ele == :wind
      assert result.modifiers.equipment[overwrite_key] == 200
      assert result.modifiers.equipment.movement_speed == 10
      assert result.modifiers.equipment.no_regen == 3
      assert result.modifiers.equipment.get_zeny == {20, 100}

      assert result.modifiers.equipment[{:auto_cast, :attack}] == [
               %{skill_id: 28, level: 1, rate: 100, flag: 3, force: 0, card_id: 0},
               %{skill_id: 28, level: 1, rate: 200, flag: 3, force: 0, card_id: 90_175}
             ]

      assert result.granted_skills == %{28 => 3}

      assert result.script_effects == [
               {:status_start, :summer, :infinite, 1},
               {:status_start, :summer, :infinite, 2},
               {:status_start, :summer, :infinite, 2}
             ]
    end

    test "registers autocasts in script order: active autobonuses, hosts by slot, then cards" do
      auto_cast = fn level ->
        {:auto_cast, %{trigger: :attack, skill_id: 28, flag: 3, force: 0}, level, 100}
      end

      autobonus =
        {:autobonus, %{trigger: :attack, battle_flag: 0, primary: [auto_cast.(1)], secondary: []},
         1_000, 10_000}

      armor = scripted_item(90_210, type: :armor, slots: 2, on_equip: [autobonus, auto_cast.(3)])
      garment = scripted_item(90_211, type: :armor, slots: 1, on_equip: [auto_cast.(2)])

      two_hander =
        scripted_item(90_212,
          type: :weapon,
          subtype: :two_handed_sword,
          weapon_level: 1,
          on_equip: [auto_cast.(4)]
        )

      garment_card = scripted_item(90_213, type: :card, on_equip: [auto_cast.(5)])
      later_id_card = scripted_item(90_215, type: :card, on_equip: [auto_cast.(6)])
      earlier_id_card = scripted_item(90_214, type: :card, on_equip: [auto_cast.(7)])

      definitions =
        Map.new(
          [armor, garment, two_hander, garment_card, later_id_card, earlier_id_card],
          &{&1.id, &1}
        )

      stub(ItemManagement, :get_item_by_id, &Map.fetch(definitions, &1))

      rows = [
        equipped_row(63, 90_212, @both_hand),
        %{equipped_row(61, 90_210, @armor_pos) | card0: 90_215, card1: 90_214},
        %{equipped_row(62, 90_211, @garment_pos) | card0: 90_213}
      ]

      folded = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), rows)

      active =
        EquipmentFold.apply_equipment_modifiers(%{
          folded
          | active_autobonuses: %{{61, 0} => 1}
        })

      assert Enum.map(active.modifiers.equipment[{:auto_cast, :attack}], &{&1.level, &1.card_id}) ==
               [{1, 0}, {2, 0}, {3, 0}, {4, 0}, {5, 90_213}, {6, 90_215}, {7, 90_214}]
    end

    test "registers on-hit status bonuses in script order, merging a repeated status and flag" do
      add_eff = fn sc, rate -> {:bonus, {:add_eff, sc}, rate} end

      armor =
        scripted_item(90_230, type: :armor, slots: 1, on_equip: [add_eff.(:sc_stun, 100)])

      garment =
        scripted_item(90_231,
          type: :armor,
          on_equip: [add_eff.(:sc_stun, 300), add_eff.(:sc_blind, 50)]
        )

      card = scripted_item(90_232, type: :card, on_equip: [add_eff.(:sc_freeze, 200)])
      arrow = scripted_item(90_233, type: :ammo, on_equip: [add_eff.(:sc_curse, 400)])

      definitions = Map.new([armor, garment, card, arrow], &{&1.id, &1})
      stub(ItemManagement, :get_item_by_id, &Map.fetch(definitions, &1))

      rows = [
        %{equipped_row(71, 90_230, @armor_pos) | card0: 90_232},
        equipped_row(72, 90_231, @garment_pos),
        equipped_row(73, 90_233, @ammo_pos)
      ]

      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), rows)

      assert Enum.map(
               result.modifiers.equipment[{:add_eff_list, :attack}],
               &{&1.sc, &1.rate, &1.arrow_rate, &1.duration}
             ) == [
               {:sc_stun, 400, 0, mode_value(4_500, 5_000)},
               {:sc_blind, 50, 0, mode_value(18_000, 30_000)},
               {:sc_curse, 0, 400, mode_value(18_000, 30_000)},
               {:sc_freeze, 200, 0, mode_value(27_000, 12_000)}
             ]
    end

    test "the worn ammunition registers no autocast" do
      arrow =
        scripted_item(90_216,
          type: :ammo,
          on_equip: [
            {:auto_cast, %{trigger: :attack, skill_id: 28, flag: 3, force: 0}, 1, 100},
            {:auto_cast, %{trigger: :when_hit, skill_id: 28, flag: 3, force: 0}, 1, 100},
            {:auto_cast, %{trigger: :on_skill, trigger_skill: 5, skill_id: 28, flag: 0, force: 0},
             1, 100}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn 90_216 -> {:ok, arrow} end)

      result =
        EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [
          equipped_row(64, 90_216, @ammo_pos)
        ])

      refute Enum.any?(Map.keys(result.modifiers.equipment), &match?({:auto_cast, _trigger}, &1))
    end

    test "flattens host and duplicate-card autobonus slots under the host row identity" do
      autobonus = fn bonus ->
        {:autobonus,
         %{trigger: :attack, battle_flag: 0, primary: [{:bonus, :atk, bonus}], secondary: []},
         1_000, 10_000}
      end

      host = scripted_item(90_184, type: :armor, slots: 2, on_equip: [autobonus.(1)])
      card = scripted_item(90_185, type: :card, on_equip: [autobonus.(2)])

      stub(ItemManagement, :get_item_by_id, fn
        90_184 -> {:ok, host}
        90_185 -> {:ok, card}
      end)

      row = %{equipped_row(43, 90_184, @armor_pos, 7) | card0: 90_185, card1: 90_185}
      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])

      assert Map.keys(result.equip_autobonuses) |> Enum.sort() == [{43, 0}, {43, 1}, {43, 2}]

      assert Enum.map(0..2, fn slot ->
               registration = result.equip_autobonuses[{43, slot}]

               {registration.item_id, registration.source_identity, registration.refine,
                registration.source_order}
             end) == [
               {90_184, {:host, 90_184}, 7, {0, 0}},
               {90_185, {:card, 0, 90_185}, 7, {0, 1}},
               {90_185, {:card, 1, 90_185}, 7, {0, 2}}
             ]

      active = %{
        result
        | active_autobonuses: %{{43, 0} => 10, {43, 1} => 11, {43, 2} => 12}
      }

      active = EquipmentFold.apply_equipment_modifiers(active)
      assert active.modifiers.equipment.atk == 5

      without_last_card = %{row | card1: 0}
      pruned = EquipmentFold.apply_equipment_modifiers(active, [without_last_card])

      assert Map.keys(pruned.equip_autobonuses) |> Enum.sort() == [{43, 0}, {43, 1}]
      assert pruned.active_autobonuses == %{{43, 0} => 10, {43, 1} => 11}
      assert pruned.modifiers.equipment.atk == 3
    end

    test "prunes an active generation when an earlier card proc source disappears" do
      autobonus = fn bonus ->
        {:autobonus,
         %{trigger: :attack, battle_flag: 0, primary: [{:bonus, :atk, bonus}], secondary: []},
         1_000, 10_000}
      end

      host = scripted_item(90_160, type: :armor, slots: 2)
      earlier = scripted_item(90_161, type: :card, on_equip: [autobonus.(10)])
      later = scripted_item(90_162, type: :card, on_equip: [autobonus.(20)])

      stub(ItemManagement, :get_item_by_id, fn
        90_160 -> {:ok, host}
        90_161 -> {:ok, earlier}
        90_162 -> {:ok, later}
      end)

      row = %{equipped_row(46, 90_160, @armor_pos) | card0: 90_161, card1: 90_162}
      folded = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])
      old_generation = 77

      active =
        EquipmentFold.apply_equipment_modifiers(%{
          folded
          | active_autobonuses: %{{46, 0} => old_generation}
        })

      assert active.modifiers.equipment.atk == 10

      shifted = EquipmentFold.apply_equipment_modifiers(active, [%{row | card0: 0}])

      assert shifted.equip_autobonuses[{46, 0}].item_id == 90_162
      assert shifted.active_autobonuses == %{}
      assert shifted.modifiers.equipment.atk == 0
      refute Map.has_key?(shifted.active_autobonuses, {46, 0})
    end

    test "records evaluated card cleanup by host row and socket order" do
      host = scripted_item(90_186, type: :armor, slots: 3)

      cleanup_card =
        scripted_item(90_187,
          type: :card,
          on_unequip: [
            {:heal, :refine, :base_level},
            {:status_end, :summer}
          ]
        )

      inert_card = scripted_item(90_179, type: :card)

      stub(ItemManagement, :get_item_by_id, fn
        90_186 -> {:ok, host}
        90_187 -> {:ok, cleanup_card}
        90_179 -> {:ok, inert_card}
      end)

      base = swordman(%Equipment{}, %{})
      base = %{base | progression: %{base.progression | base_level: 20}}

      row = %{
        equipped_row(44, 90_186, @armor_pos, 7)
        | card0: 90_187,
          card1: 90_187,
          card2: 90_179
      }

      second_row = %{equipped_row(45, 90_186, @garment_pos, 4) | card2: 90_187}
      result = EquipmentFold.apply_equipment_modifiers(base, [row, second_row])

      expected = %{
        {44, 0} => %{
          refine: 7,
          source_order: {0, 0},
          effects: [{:heal, 7, 20}, {:status_end, :summer}]
        },
        {44, 1} => %{
          refine: 7,
          source_order: {0, 1},
          effects: [{:heal, 7, 20}, {:status_end, :summer}]
        },
        {45, 2} => %{
          refine: 4,
          source_order: {1, 2},
          effects: [{:heal, 4, 20}, {:status_end, :summer}]
        }
      }

      assert result.unequip_effects == expected
      assert EquipmentFold.apply_equipment_modifiers(result).unequip_effects == expected
      assert EquipmentFold.apply_equipment_modifiers(result, []).unequip_effects == %{}
    end

    test "rejects card cleanup without persistent host row identity" do
      host = scripted_item(90_167, type: :armor, slots: 1)
      card = scripted_item(90_168, type: :card, on_unequip: [{:status_end, :summer}])

      stub(ItemManagement, :get_item_by_id, fn
        90_167 -> {:ok, host}
        90_168 -> {:ok, card}
      end)

      row = %{equipped(90_167, @armor_pos) | card0: 90_168}

      assert_raise ArgumentError, ~r/unequip script requires a persistent positive row id/, fn ->
        EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])
      end
    end

    test "keys each ordered registration by persistent row id and zero-based local index" do
      nested =
        {:autobonus,
         %{trigger: :attack, battle_flag: 0, primary: [{:bonus, :def, 99}], secondary: []}, 1_000,
         1_000}

      primary = [{:bonus, :atk, :refine}, {:status_start, :blessing, 5_000, 2}, nested]
      secondary = [{:status_end, :blessing}]

      first =
        scripted_item(90_198,
          on_equip: [
            {:autobonus,
             %{
               trigger: :attack,
               battle_flag: 3,
               primary: primary,
               secondary: secondary
             }, 250, 7_000},
            {:autobonus,
             %{
               trigger: :when_hit,
               battle_flag: 5,
               primary: [{:bonus, :def, 4}],
               secondary: []
             }, 500, 8_000}
          ]
        )

      second =
        scripted_item(90_199,
          on_equip: [
            {:autobonus,
             %{
               trigger: {:on_skill, 28},
               battle_flag: 0,
               primary: [{:grant_skill, 29, 3}],
               secondary: []
             }, 1_000, 9_000}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_198 -> {:ok, first}
        90_199 -> {:ok, second}
      end)

      rows = [equipped_row(41, 90_198, @right_hand, 6), equipped_row(73, 90_199, @left_hand)]
      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), rows)

      assert Map.keys(result.equip_autobonuses) |> Enum.sort() == [{41, 0}, {41, 1}, {73, 0}]

      assert result.equip_autobonuses[{41, 0}] == %{
               item_id: 90_198,
               source_identity: {:host, 90_198},
               refine: 6,
               source_order: {0, 0},
               trigger: :attack,
               rate: 250,
               duration_ms: 7_000,
               battle_flag: 3,
               primary: primary,
               secondary: secondary,
               secondary_effects: [{:status_end, :blessing}]
             }

      assert result.equip_autobonuses[{41, 1}].source_order == {0, 1}
      assert result.equip_autobonuses[{73, 0}].source_order == {1, 0}
      assert result.equip_autobonuses[{73, 0}].primary == [{:grant_skill, 29, 3}]
      assert Enum.map(result.worn_items, & &1.id) == [41, 73]
      assert result.script_effects == []

      active =
        EquipmentFold.apply_equipment_modifiers(%{result | active_autobonuses: %{{41, 0} => 1}})

      assert active.modifiers.equipment.atk == 6
      assert active.script_effects == [{:status_start, :blessing, 5_000, 2}]
      assert Map.keys(active.equip_autobonuses) |> Enum.sort() == [{41, 0}, {41, 1}, {73, 0}]

      refolded = EquipmentFold.apply_equipment_modifiers(result)
      assert refolded.equip_autobonuses == result.equip_autobonuses
    end

    test "keeps later lexical keys stable when preceding registrations toggle" do
      registration = fn primary, rate ->
        {:autobonus, %{trigger: :attack, battle_flag: 0, primary: primary, secondary: []}, rate,
         10_000}
      end

      later_primary = [{:bonus, :atk, 7}]

      item =
        scripted_item(90_190,
          on_equip: [
            {:if, {:>, :base_level, 10},
             [
               {:if, {:>, :job_level, 5}, [registration.([{:bonus, :atk, 100}], 1_000)], []}
             ], []},
            registration.([{:bonus, :atk, 200}], {:-, :refine, 5}),
            registration.(later_primary, 1_000)
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn 90_190 -> {:ok, item} end)

      row = equipped_row(19, 90_190, @armor_pos, 5)
      folded = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), [row])

      assert Map.keys(folded.equip_autobonuses) == [{19, 2}]
      assert folded.equip_autobonuses[{19, 2}].primary == later_primary
      assert folded.equip_autobonuses[{19, 2}].source_order == {0, 2}

      toggled =
        folded
        |> Map.put(:active_autobonuses, %{{19, 2} => 8})
        |> Map.update!(:progression, &%{&1 | base_level: 20, job_level: 10})
        |> EquipmentFold.apply_equipment_modifiers([equipped_row(19, 90_190, @armor_pos, 6)])

      assert Map.keys(toggled.equip_autobonuses) |> Enum.sort() == [{19, 0}, {19, 1}, {19, 2}]
      assert toggled.active_autobonuses == %{{19, 2} => 8}
      assert toggled.equip_autobonuses[{19, 2}].primary == later_primary
      assert toggled.modifiers.equipment.atk == 7

      gated_again =
        toggled
        |> Map.update!(:progression, &%{&1 | base_level: 1, job_level: 1})
        |> EquipmentFold.apply_equipment_modifiers([row])

      assert Map.keys(gated_again.equip_autobonuses) == [{19, 2}]
      assert gated_again.active_autobonuses == %{{19, 2} => 8}
      assert gated_again.modifiers.equipment.atk == 7
    end

    test "merges active primaries in the order their sources run rather than row-id order" do
      autobonus = fn element ->
        {:autobonus,
         %{
           trigger: :attack,
           battle_flag: 0,
           primary: [{:set, :atk_ele, element}],
           secondary: []
         }, 1_000, 10_000}
      end

      first = scripted_item(90_188, on_equip: [autobonus.(:fire)])
      second = scripted_item(90_189, on_equip: [autobonus.(:wind)])

      stub(ItemManagement, :get_item_by_id, fn
        90_188 -> {:ok, first}
        90_189 -> {:ok, second}
      end)

      rows = [equipped_row(90, 90_188, @armor_pos), equipped_row(10, 90_189, @garment_pos)]
      folded = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), rows)

      active =
        EquipmentFold.apply_equipment_modifiers(%{
          folded
          | active_autobonuses: %{{10, 0} => 2, {90, 0} => 1}
        })

      assert active.equip_autobonuses[{90, 0}].source_order == {0, 0}
      assert active.equip_autobonuses[{10, 0}].source_order == {1, 0}
      assert active.modifiers.equipment.atk_ele == :fire
    end

    test "rejects an autobonus source without persistent row identity" do
      item =
        scripted_item(90_191,
          on_equip: [
            {:autobonus, %{trigger: :attack, battle_flag: 0, primary: [], secondary: []}, 1_000,
             1_000}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn 90_191 -> {:ok, item} end)

      assert_raise ArgumentError, ~r/requires a persistent positive row id/, fn ->
        EquipmentFold.apply_equipment_modifiers(
          swordman(%Equipment{}, %{}),
          [equipped(90_191, @armor_pos)]
        )
      end
    end

    test "retains registration row identity from an index-keyed inventory map" do
      item =
        scripted_item(90_192,
          on_equip: [
            {:autobonus, %{trigger: :attack, battle_flag: 0, primary: [], secondary: []}, 1_000,
             1_000}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn 90_192 -> {:ok, item} end)
      row = equipped_row(88, 90_192, @armor_pos)

      result = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), %{4 => row})

      assert [%{id: 88}] = result.worn_items
      assert Map.has_key?(result.equip_autobonuses, {88, 0})
    end

    test "rebuilds registrations and prunes only active keys whose source disappeared" do
      registration = fn trigger ->
        {:autobonus,
         %{trigger: trigger, battle_flag: 0, primary: [{:bonus, :atk, 1}], secondary: []}, 1_000,
         10_000}
      end

      first = scripted_item(90_196, on_equip: [registration.(:attack)])
      second = scripted_item(90_197, on_equip: [registration.(:when_hit)])

      stub(ItemManagement, :get_item_by_id, fn
        90_196 -> {:ok, first}
        90_197 -> {:ok, second}
      end)

      rows = [equipped_row(11, 90_196, @armor_pos), equipped_row(12, 90_197, @garment_pos)]
      folded = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), rows)

      active = %{{11, 0} => 4, {12, 0} => 9, {999, 0} => 2}

      refolded =
        EquipmentFold.apply_equipment_modifiers(%{folded | active_autobonuses: active}, [hd(rows)])

      assert Map.keys(refolded.equip_autobonuses) == [{11, 0}]
      assert refolded.active_autobonuses == %{{11, 0} => 4}
    end

    test "re-evaluates surviving active primary modifiers and grants from current inputs" do
      primary = [
        {:bonus, :atk, {:+, :base_level, :job_level}},
        {:bonus, :str, {:stat, :str}},
        {:bonus, :heal_power, {:skill_lv, 5}},
        {:bonus, :critical, :refine},
        {:bonus, :movement_speed, 5},
        {:grant_skill, 28, {:skill_lv, 5}}
      ]

      item =
        scripted_item(90_195,
          on_equip: [
            {:bonus, :atk, 10},
            {:bonus, :movement_speed, 10},
            {:grant_skill, 28, 3},
            {:autobonus, %{trigger: :attack, battle_flag: 0, primary: primary, secondary: []},
             1_000, 10_000}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn 90_195 -> {:ok, item} end)

      base = %{
        swordman(%Equipment{}, %{})
        | modifiers: %Modifiers{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }

      row = equipped_row(31, 90_195, @armor_pos, 2)
      folded = EquipmentFold.apply_equipment_modifiers(base, [row])
      refute Map.has_key?(folded.modifiers.equipment, :critical)
      assert folded.granted_skills == %{28 => 3}

      current = %{
        folded
        | active_autobonuses: %{{31, 0} => 7},
          base_stats: %{folded.base_stats | str: 12},
          progression: %{
            folded.progression
            | base_level: 60,
              job_level: 20,
              learned_skills: %{5 => 6}
          }
      }

      active = EquipmentFold.apply_equipment_modifiers(current)

      assert active.active_autobonuses == %{{31, 0} => 7}
      assert active.modifiers.equipment.atk == 90
      assert active.modifiers.equipment.str == 12
      assert active.modifiers.equipment.heal_power == 6
      assert active.modifiers.equipment.critical == 2
      assert active.modifiers.equipment.movement_speed == 10
      assert active.granted_skills == %{28 => 6}

      refined =
        EquipmentFold.apply_equipment_modifiers(active, [equipped_row(31, 90_195, @armor_pos, 7)])

      assert refined.modifiers.equipment.critical == 7
      assert refined.active_autobonuses == %{{31, 0} => 7}
    end

    test "queues every worn script's status starts in script order on each full fold" do
      first =
        scripted_item(90_193,
          on_equip: [
            {:status_start, :summer, 1_000, 1},
            {:status_start, :summer, 1_500, 2}
          ]
        )

      second = scripted_item(90_194, on_equip: [{:status_start, :summer, :infinite, 3}])

      stub(ItemManagement, :get_item_by_id, fn
        90_193 -> {:ok, first}
        90_194 -> {:ok, second}
      end)

      first_row = equipped_row(51, 90_193, @armor_pos)
      second_row = equipped_row(52, 90_194, @garment_pos)
      base = swordman(%Equipment{}, %{})

      both = EquipmentFold.apply_equipment_modifiers(base, [first_row, second_row])

      assert both.script_effects == [
               {:status_start, :summer, :infinite, 3},
               {:status_start, :summer, 1_000, 1},
               {:status_start, :summer, 1_500, 2}
             ]

      one = EquipmentFold.apply_equipment_modifiers(%{both | script_effects: []}, [first_row])

      assert one.script_effects == [
               {:status_start, :summer, 1_000, 1},
               {:status_start, :summer, 1_500, 2}
             ]

      refolded = EquipmentFold.apply_equipment_modifiers(one)
      assert refolded.script_effects == one.script_effects ++ one.script_effects

      none = EquipmentFold.apply_equipment_modifiers(%{one | script_effects: []}, [])
      assert none.script_effects == []
    end

    test "folds an on_equip program alongside the flat attack column, no double-count" do
      item = scripted_item(90_201, attack: 10, on_equip: [{:bonus, :atk, 5}])
      stub(ItemManagement, :get_item_by_id, fn 90_201 -> {:ok, item} end)

      result = with_equipped(equipped(90_201, @right_hand))

      # flat attack 10 + script atk 5, summed once into the same :atk slot
      assert result.modifiers.equipment.atk == 15
      assert result.combat_stats.atk == 15
    end

    test "a script-only key not pre-seeded in the accumulator still lands" do
      item = scripted_item(90_205, on_equip: [{:bonus, :str, 3}])
      stub(ItemManagement, :get_item_by_id, fn 90_205 -> {:ok, item} end)

      result = with_equipped(equipped(90_205, @armor_pos))

      assert result.modifiers.equipment.str == 3
      # and it feeds every STR-derived stat: base ATK = STR + level/4 = 3
      assert result.combat_stats.atk == 3
    end

    test "equipment :hit/:flee/:critical from on_equip reach combat_stats" do
      item =
        scripted_item(90_202,
          on_equip: [{:bonus, :hit, 7}, {:bonus, :flee, 5}, {:bonus, :critical, 4}]
        )

      stub(ItemManagement, :get_item_by_id, fn 90_202 -> {:ok, item} end)

      result = with_equipped(equipped(90_202, @armor_pos))

      baseline = with_equipped_items([])
      assert result.combat_stats.hit == baseline.combat_stats.hit + 7
      assert result.combat_stats.flee == baseline.combat_stats.flee + 5
      assert result.combat_stats.critical == baseline.combat_stats.critical + 4
    end

    @tag game_mode: :renewal
    test "an on_equip :pow bonus raises patk and base ATK via the SP-B derivation" do
      item = scripted_item(90_203, on_equip: [{:bonus, :pow, 3}])
      stub(ItemManagement, :get_item_by_id, fn 90_203 -> {:ok, item} end)

      result = with_equipped(equipped(90_203, @armor_pos))

      # POW 3 -> base ATK 5*3 = 15; patk = div(pow_eff, 3) = div(3, 3) = 1
      assert result.combat_stats.atk == 15
      assert result.combat_stats.patk == 1
    end

    test "a refine-scaled on_equip program evaluates against the item's refine" do
      item = scripted_item(90_204, on_equip: [{:bonus, :critical, :refine}])
      stub(ItemManagement, :get_item_by_id, fn 90_204 -> {:ok, item} end)

      unrefined = with_equipped(refined(90_204, @armor_pos, 0))
      refined_7 = with_equipped(refined(90_204, @armor_pos, 7))

      assert unrefined.combat_stats.critical == 1
      assert refined_7.combat_stats.critical == 8
    end

    defp with_equipped_items(items) do
      swordman(%Equipment{}, %{})
      |> EquipmentFold.apply_equipment_modifiers(items)
      |> Calculator.calculate_combat_stats()
    end

    test "two items granting the same tuple bonus stack additively" do
      weapon = scripted_item(90_206, on_equip: [{:bonus, {:addrace, :brute}, 20}])
      shield = scripted_item(90_207, on_equip: [{:bonus, {:addrace, :brute}, 15}])

      stub(ItemManagement, :get_item_by_id, fn
        90_206 -> {:ok, weapon}
        90_207 -> {:ok, shield}
      end)

      both =
        with_equipped_items([
          equipped(90_206, @right_hand),
          equipped(90_207, @left_hand)
        ])

      assert both.modifiers.equipment[{:addrace, :brute}] == 35

      weapon_only = with_equipped_items([equipped(90_206, @right_hand)])
      assert weapon_only.modifiers.equipment[{:addrace, :brute}] == 20

      unequipped = with_equipped_items([])
      refute Map.has_key?(unequipped.modifiers.equipment, {:addrace, :brute})
    end

    test "bAllStats raises every primary stat but leaves the trait stats alone" do
      item = scripted_item(90_210, on_equip: [{:bonus, :all_stats, 3}])
      stub(ItemManagement, :get_item_by_id, fn 90_210 -> {:ok, item} end)

      result = with_equipped(equipped(90_210, @armor_pos))

      for stat <- [:str, :agi, :vit, :int, :dex, :luk] do
        assert Stats.get_effective_stat(result, stat) == 3
      end

      for trait <- [:pow, :sta, :wis, :spl, :con, :crt] do
        assert Stats.get_effective_stat(result, trait) == 0
      end

      assert result.combat_stats.atk == mode_value(4, 3)
      assert result.combat_stats.patk == 0
    end

    test "bAtkRate scales base ATK only, after the STR derivation" do
      item = scripted_item(90_211, on_equip: [{:bonus, :str, 4}, {:bonus, :atk_rate, 50}])
      stub(ItemManagement, :get_item_by_id, fn 90_211 -> {:ok, item} end)

      result = with_equipped(equipped(90_211, @armor_pos))

      # base ATK = trunc(4 + 1/4) = 4, then +50% -> div(4 * 150, 100) = 6
      assert result.combat_stats.atk == 6
    end

    test "bMatkRate scales the whole MATK band but not the heal band" do
      item = scripted_item(90_212, on_equip: [{:bonus, :int, 10}, {:bonus, :matk_rate, 50}])
      stub(ItemManagement, :get_item_by_id, fn 90_212 -> {:ok, item} end)

      result = with_equipped(equipped(90_212, @armor_pos))

      assert result.combat_stats.matk_max == mode_value(22, 21)
      assert result.combat_stats.matk_min == mode_value(22, 16)
      assert result.combat_stats.heal_matk_min == mode_value(15, 11)
      assert result.combat_stats.heal_matk_max == mode_value(15, 14)
    end

    test "signed equipment DEF rates fold additively before scaling" do
      armor = scripted_item(90_260, defense: 40, on_equip: [{:bonus, :def_rate, 30}])
      garment = scripted_item(90_261, defense: 60, on_equip: [{:bonus, :def_rate, -10}])

      stub(ItemManagement, :get_item_by_id, fn
        90_260 -> {:ok, armor}
        90_261 -> {:ok, garment}
      end)

      result =
        with_equipped_items([
          equipped(90_260, @armor_pos),
          equipped(90_261, @garment_pos)
        ])

      assert result.modifiers.equipment.def == 100
      assert result.modifiers.equipment.def_rate == 20
      assert result.combat_stats.def == 120
    end

    test "bAspdRate accumulates as a delta off the neutral 100 rate" do
      item = scripted_item(90_213, on_equip: [{:bonus, :aspd_rate, 10}])
      stub(ItemManagement, :get_item_by_id, fn 90_213 -> {:ok, item} end)

      result = with_equipped(equipped(90_213, @armor_pos))

      assert result.modifiers.equipment.aspd_rate == 110
    end

    test "two items each granting bAspdRate stack off the same neutral base" do
      first = scripted_item(90_214, on_equip: [{:bonus, :aspd_rate, 10}])
      second = scripted_item(90_215, on_equip: [{:bonus, :aspd_rate, 5}])

      stub(ItemManagement, :get_item_by_id, fn
        90_214 -> {:ok, first}
        90_215 -> {:ok, second}
      end)

      result =
        with_equipped_items([equipped(90_214, @right_hand), equipped(90_215, @left_hand)])

      assert result.modifiers.equipment.aspd_rate == 115
    end

    test "a :set instruction stores the constant and the last script to run wins" do
      fire = scripted_item(90_216, on_equip: [{:set, :atk_ele, :fire}])
      wind = scripted_item(90_217, on_equip: [{:set, :atk_ele, :wind}])

      stub(ItemManagement, :get_item_by_id, fn
        90_216 -> {:ok, fire}
        90_217 -> {:ok, wind}
      end)

      one = with_equipped_items([equipped(90_216, @right_hand)])
      assert one.modifiers.equipment.atk_ele == :fire

      # Constants overwrite rather than sum, so the script that runs last wins:
      # the left hand's runs before the right hand's whatever the list order.
      both = with_equipped_items([equipped(90_216, @right_hand), equipped(90_217, @left_hand)])
      assert both.modifiers.equipment.atk_ele == :fire
    end

    test "defender proc fields keep the value of the script that runs last" do
      key = {:def_set_race_rate, :player_human}
      first = scripted_item(90_250, on_equip: [{:bonus, key, 10_000}])
      second = scripted_item(90_251, on_equip: [{:bonus, key, 5_000}])

      stub(ItemManagement, :get_item_by_id, fn
        90_250 -> {:ok, first}
        90_251 -> {:ok, second}
      end)

      result =
        with_equipped_items([equipped(90_250, @right_hand), equipped(90_251, @left_hand)])

      assert result.modifiers.equipment[key] == 10_000
    end

    test "a worn script reads the skills granted by the scripts that ran before it, in slot order" do
      reader =
        scripted_item(90_260,
          on_equip: [{:if, {:>, {:skill_lv, 157}, 0}, [{:bonus, :def, 300}], []}]
        )

      granter = scripted_item(90_261, on_equip: [{:grant_skill, 157, 1}])

      stub(ItemManagement, :get_item_by_id, fn
        90_260 -> {:ok, reader}
        90_261 -> {:ok, granter}
      end)

      base = swordman(%Equipment{}, %{})

      granted_first =
        EquipmentFold.apply_equipment_modifiers(base, [
          equipped(90_260, @armor_pos),
          equipped(90_261, @garment_pos)
        ])

      granted_after =
        EquipmentFold.apply_equipment_modifiers(base, [
          equipped(90_261, @armor_pos),
          equipped(90_260, @garment_pos)
        ])

      assert granted_first.modifiers.equipment.def == 300
      assert granted_after.modifiers.equipment.def == 0
      assert granted_after.granted_skills == %{157 => 1}
    end

    test "an active autobonus's grant is seen by every worn script" do
      autobonus =
        {:autobonus,
         %{trigger: :attack, battle_flag: 0, primary: [{:grant_skill, 157, 1}], secondary: []},
         1_000, 10_000}

      granter = scripted_item(90_267, on_equip: [autobonus])

      reader =
        scripted_item(90_268,
          on_equip: [{:if, {:>, {:skill_lv, 157}, 0}, [{:bonus, :def, 300}], []}]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_267 -> {:ok, granter}
        90_268 -> {:ok, reader}
      end)

      rows = [equipped_row(70, 90_267, @garment_pos), equipped_row(71, 90_268, @armor_pos)]
      folded = EquipmentFold.apply_equipment_modifiers(swordman(%Equipment{}, %{}), rows)

      active =
        EquipmentFold.apply_equipment_modifiers(%{folded | active_autobonuses: %{{70, 0} => 1}})

      assert folded.modifiers.equipment.def == 0
      assert active.active_autobonuses == %{{70, 0} => 1}
      assert active.modifiers.equipment.def == 300
      assert active.granted_skills == %{157 => 1}
    end

    test "cards run after every worn item's own script" do
      reader_host =
        scripted_item(90_262,
          on_equip: [{:if, {:>, {:skill_lv, 157}, 0}, [{:bonus, :def, 300}], []}]
        )

      granting_host = scripted_item(90_263, slots: 1, on_equip: [{:grant_skill, 157, 1}])
      reading_host = scripted_item(90_264, slots: 1)
      granting_card = scripted_item(90_265, type: :card, on_equip: [{:grant_skill, 157, 1}])

      reading_card =
        scripted_item(90_266,
          type: :card,
          on_equip: [{:if, {:>, {:skill_lv, 157}, 0}, [{:bonus, :mdef, 15}], []}]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_262 -> {:ok, reader_host}
        90_263 -> {:ok, granting_host}
        90_264 -> {:ok, reading_host}
        90_265 -> {:ok, granting_card}
        90_266 -> {:ok, reading_card}
      end)

      base = swordman(%Equipment{}, %{})

      card_grant =
        EquipmentFold.apply_equipment_modifiers(base, [
          %{equipped(90_264, @garment_pos) | card0: 90_265},
          equipped(90_262, @armor_pos)
        ])

      host_grant =
        EquipmentFold.apply_equipment_modifiers(base, [
          %{equipped(90_264, @garment_pos) | card0: 90_266},
          equipped(90_263, @armor_pos)
        ])

      assert card_grant.modifiers.equipment.def == 0
      assert host_grant.modifiers.equipment.mdef == 15
    end

    test "bSpeedRate does not stack across items — the strongest one wins" do
      boots = scripted_item(90_218, on_equip: [{:bonus, :movement_speed, 25}])
      cape = scripted_item(90_219, on_equip: [{:bonus, :movement_speed, 10}])

      stub(ItemManagement, :get_item_by_id, fn
        90_218 -> {:ok, boots}
        90_219 -> {:ok, cape}
      end)

      both = with_equipped_items([equipped(90_218, @right_hand), equipped(90_219, @left_hand)])
      assert both.modifiers.equipment.movement_speed == 25

      reversed =
        with_equipped_items([equipped(90_219, @left_hand), equipped(90_218, @right_hand)])

      assert reversed.modifiers.equipment.movement_speed == 25
    end

    test "a per-skill SP rate sums across equipment up to the source cap" do
      first = scripted_item(90_283, on_equip: [{:bonus, {:skill_use_sp_rate, 28}, 9_000}])
      second = scripted_item(90_284, on_equip: [{:bonus, {:skill_use_sp_rate, 28}, 9_000}])

      stub(ItemManagement, :get_item_by_id, fn
        90_283 -> {:ok, first}
        90_284 -> {:ok, second}
      end)

      stats = with_equipped_items([equipped(90_283, @right_hand), equipped(90_284, @left_hand)])
      assert stats.modifiers.equipment[{:skill_use_sp_rate, 28}] == 10_000
    end

    test "global fixed cast rate keeps the strongest reduction across equipment" do
      first = scripted_item(90_281, on_equip: [{:bonus, :fixcast_rate, -20}])
      second = scripted_item(90_282, on_equip: [{:bonus, :fixcast_rate, -50}])

      stub(ItemManagement, :get_item_by_id, fn
        90_281 -> {:ok, first}
        90_282 -> {:ok, second}
      end)

      stats = with_equipped_items([equipped(90_281, @right_hand), equipped(90_282, @left_hand)])
      assert stats.modifiers.equipment.fixcast_rate == -50
    end

    test "bSpeedAddRate stacks across items independently of bSpeedRate" do
      boots =
        scripted_item(90_264,
          on_equip: [{:bonus, :movement_speed, 25}, {:bonus, :movement_speed_add, 15}]
        )

      cape =
        scripted_item(90_265,
          on_equip: [{:bonus, :movement_speed, 10}, {:bonus, :movement_speed_add, 20}]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_264 -> {:ok, boots}
        90_265 -> {:ok, cape}
      end)

      result =
        with_equipped_items([equipped(90_264, @right_hand), equipped(90_265, @left_hand)])

      assert result.modifiers.equipment.movement_speed == 25
      assert result.modifiers.equipment.movement_speed_add == 35
    end

    test "no-regen masks combine and get-zeny keeps the highest-chance pair across items" do
      first =
        scripted_item(90_266,
          on_equip: [
            {:bonus, :no_regen, 1},
            {:paired_choice, :get_zeny, 500, 10}
          ]
        )

      second =
        scripted_item(90_267,
          on_equip: [
            {:bonus, :no_regen, 2},
            {:paired_choice, :get_zeny, 100, 25}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_266 -> {:ok, first}
        90_267 -> {:ok, second}
      end)

      result =
        with_equipped_items([equipped(90_266, @right_hand), equipped(90_267, @left_hand)])

      assert result.modifiers.equipment.no_regen == 3
      assert result.modifiers.equipment.get_zeny == {25, 100}
    end

    test "bPerfectHitRate keeps the strongest item while AddRate stacks" do
      first =
        scripted_item(90_262,
          on_equip: [
            {:bonus, :perfect_hit_rate, 25},
            {:bonus, :perfect_hit, 2}
          ]
        )

      second =
        scripted_item(90_263,
          on_equip: [
            {:bonus, :perfect_hit_rate, 10},
            {:bonus, :perfect_hit, 3}
          ]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_262 -> {:ok, first}
        90_263 -> {:ok, second}
      end)

      result =
        with_equipped_items([equipped(90_262, @right_hand), equipped(90_263, @left_hand)])

      assert result.modifiers.equipment.perfect_hit_rate == 25
      assert result.modifiers.equipment.perfect_hit == 5
    end

    test "bFlee2 reaches perfect dodge in the per-mille units the roll uses" do
      item = scripted_item(90_220, on_equip: [{:bonus, :perfect_dodge, 30}])
      stub(ItemManagement, :get_item_by_id, fn 90_220 -> {:ok, item} end)

      result = with_equipped(equipped(90_220, @armor_pos))

      assert result.combat_stats.perfect_dodge == 40
      assert with_equipped_items([]).combat_stats.perfect_dodge == 10
    end

    test "bSplashRange does not stack across items — the widest one wins" do
      weapon = scripted_item(90_222, on_equip: [{:bonus, :splash_range, 1}])
      shield = scripted_item(90_223, on_equip: [{:bonus, :splash_range, 1}])

      stub(ItemManagement, :get_item_by_id, fn
        90_222 -> {:ok, weapon}
        90_223 -> {:ok, shield}
      end)

      both = with_equipped_items([equipped(90_222, @right_hand), equipped(90_223, @left_hand)])

      assert both.modifiers.equipment.splash_range == 1
    end

    test "both bHPDrainRate halves stack on ordinary gear but ignore a shield's script" do
      weapon =
        scripted_item(90_224,
          on_equip: [{:bonus, :hp_drain_rate, 50}, {:bonus, :hp_drain_percent, 5}]
        )

      other =
        scripted_item(90_225,
          on_equip: [{:bonus, :hp_drain_rate, 30}, {:bonus, :hp_drain_percent, 1}]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_224 -> {:ok, weapon}
        90_225 -> {:ok, other}
      end)

      weapon = equipped(90_224, @right_hand)
      both = with_equipped_items([weapon, equipped(90_225, @armor_pos)])
      assert both.modifiers.equipment.hp_drain_rate == 80
      assert both.modifiers.equipment.hp_drain_percent == 6

      shield = with_equipped_items([weapon, equipped(90_225, @left_hand)])
      assert shield.modifiers.equipment.hp_drain_rate == 50
      assert shield.modifiers.equipment.hp_drain_percent == 5
    end

    test "magic reflect and immunity bonuses sum across worn items" do
      first =
        scripted_item(90_226,
          on_equip: [{:bonus, :magic_damage_return, 5}, {:bonus, :no_magic_damage, 60}]
        )

      second =
        scripted_item(90_227,
          on_equip: [{:bonus, :magic_damage_return, 7}, {:bonus, :no_magic_damage, 60}]
        )

      stub(ItemManagement, :get_item_by_id, fn
        90_226 -> {:ok, first}
        90_227 -> {:ok, second}
      end)

      both =
        with_equipped_items([equipped(90_226, @right_hand), equipped(90_227, @left_hand)])

      assert both.modifiers.equipment.magic_damage_return == 12
      assert both.modifiers.equipment.no_magic_damage == 120
    end

    test "bHealPower lands on its own equipment key, separate from hplus" do
      item = scripted_item(90_221, on_equip: [{:bonus, :heal_power, 15}])
      stub(ItemManagement, :get_item_by_id, fn 90_221 -> {:ok, item} end)

      result = with_equipped(equipped(90_221, @armor_pos))

      assert Stats.get_equipment_modifier(result, :heal_power) == 15
      assert result.combat_stats.hplus == 0
    end

    test "bAddItemHealRate is exposed through the item heal rate reader" do
      stats = %Stats{modifiers: %Modifiers{equipment: %{item_heal_rate: 20}}}

      assert Stats.get_item_heal_rate(stats) == 20
    end
  end

  describe "hp/sp capacity equipment bonuses" do
    defp level_75_stats(equipment_modifiers) do
      %Stats{
        base_stats: %{vit: 50, str: 1, agi: 1, int: 1, dex: 1, luk: 1},
        progression: %{
          base_level: 75,
          job_level: 1,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: %{}
        },
        equipment: %Equipment{},
        modifiers: %{
          equipment: equipment_modifiers,
          status_effects: %{},
          job_bonuses: %{}
        }
      }
      |> Calculator.calculate_stats()
    end

    test "the level-75 baseline is unchanged with no capacity bonuses" do
      assert level_75_stats(%{}).derived_stats.max_hp == 615
    end

    test "bMaxHP adds flat HP on top of the VIT-scaled base" do
      assert level_75_stats(%{max_hp: 1000}).derived_stats.max_hp == 1615
    end

    test "bMaxHPrate scales the post-flat total" do
      # 615 * 1.10 = 676.5 -> 676
      assert level_75_stats(%{max_hp_rate: 10}).derived_stats.max_hp == 676
    end

    test "bMaxHP applies before bMaxHPrate, matching the renewal order" do
      # (615 + 1000) * 1.10 = 1776.5 -> 1776
      assert level_75_stats(%{max_hp: 1000, max_hp_rate: 10}).derived_stats.max_hp == 1776
    end

    test "bMaxSP adds flat SP and bMaxSPrate scales the total" do
      baseline = level_75_stats(%{}).derived_stats.max_sp

      assert level_75_stats(%{max_sp: 200}).derived_stats.max_sp == baseline + 200
      assert baseline == 85
      assert level_75_stats(%{max_sp_rate: 10}).derived_stats.max_sp == 94
    end
  end

  describe "view extractors" do
    test "head_top_view returns item view for equipped head-top" do
      equipment = Stats.equipment_from_inventory([equipped(@wedding_veil, @head_top_pos)])
      assert Appearance.head_top_view(equipment) == 44
    end

    test "head_top_view returns 0 for empty slot" do
      assert Appearance.head_top_view(%Equipment{}) == 0
    end

    test "head_mid_view returns item view for equipped head-mid" do
      equipment = Stats.equipment_from_inventory([equipped(@sunglasses, @head_mid_pos)])
      assert Appearance.head_mid_view(equipment) == 12
    end

    test "head_mid_view returns 0 for empty slot" do
      assert Appearance.head_mid_view(%Equipment{}) == 0
    end

    test "head_bottom_view returns item view for equipped head-low" do
      equipment = Stats.equipment_from_inventory([equipped(@flu_mask, @head_low_pos)])
      assert Appearance.head_bottom_view(equipment) == 8
    end

    test "head_bottom_view returns 0 for empty slot" do
      assert Appearance.head_bottom_view(%Equipment{}) == 0
    end

    test "robe_view returns item view for equipped garment" do
      {:ok, garment} = ItemManagement.get_item_by_id(@muffler)
      stub(ItemManagement, :get_item_by_id, fn @muffler -> {:ok, %{garment | view: 2}} end)
      equipment = Stats.equipment_from_inventory([equipped(@muffler, @garment_pos)])
      assert Appearance.robe_view(equipment) == 2
    end

    test "robe_view returns 0 for empty slot" do
      assert Appearance.robe_view(%Equipment{}) == 0
    end

    test "shield_view returns item view for a real shield" do
      equipment = Stats.equipment_from_inventory([equipped(@guard, @left_hand)])
      assert Appearance.shield_view(equipment) == 1
    end

    test "shield_view returns 0 for empty slot" do
      assert Appearance.shield_view(%Equipment{}) == 0
    end

    test "shield_view returns 0 when left_hand holds a two-handed weapon" do
      equipment = Stats.equipment_from_inventory([equipped(@ixion_wing, @both_hand)])
      assert Appearance.shield_view(equipment) == 0
    end
  end

  defp status_stats(status_effects, current \\ %{hp: 1, sp: 1}) do
    %Stats{
      base_stats: %{str: 10, agi: 30, vit: 25, int: 30, dex: 20, luk: 10},
      progression: %{
        base_level: 50,
        job_level: 25,
        base_exp: 0,
        job_exp: 0,
        job_id: 0,
        learned_skills: %{}
      },
      current_state: current,
      equipment: %Equipment{},
      modifiers: %{equipment: %{}, status_effects: status_effects, job_bonuses: %{}}
    }
    |> Calculator.calculate_stats()
  end

  describe "status ASPD modifiers" do
    test "flat ASPD uses the active stat or attack-delay scaling" do
      base_stats = status_stats(%{})
      base = base_stats.derived_stats.aspd
      agi = Stats.get_effective_stat(base_stats, :agi)

      # A flat bonus of 200 contributes exactly 200 * AGI / 200 = AGI points.
      boosted = status_stats(%{aspd: 200}).derived_stats.aspd

      assert boosted == mode_value(min(base + agi, 190), 190)
      assert boosted > base
    end

    test "flat ASPD is clamped at the job's fastest ASPD" do
      assert status_stats(%{aspd: 2000}).derived_stats.aspd == 190
    end

    test "ASPD rate applies to the active formula before the final cap" do
      base = status_stats(%{}).derived_stats.aspd
      boosted = status_stats(%{aspd_rate: 5}).derived_stats.aspd

      assert base == mode_value(161, 157)
      assert boosted == mode_value(162, 160)
      assert boosted > base
    end

    test "no aspd_rate status leaves ASPD at the 100 baseline" do
      assert status_stats(%{aspd_rate: 0}).derived_stats.aspd ==
               status_stats(%{}).derived_stats.aspd
    end

    test "aspd_penalty_rate increases attack delay after positive ASPD modifiers" do
      unpenalized = status_stats(%{aspd_rate: 5}).derived_stats.aspd
      penalized = status_stats(%{aspd_rate: 5, aspd_penalty_rate: 250}).derived_stats.aspd

      assert unpenalized == mode_value(162, 160)
      assert penalized == mode_value(153, 149)
      assert penalized < unpenalized
    end

    test "no ASPD penalty preserves the calculated ASPD" do
      assert status_stats(%{aspd_rate: 5, aspd_penalty_rate: 0}).derived_stats.aspd ==
               status_stats(%{aspd_rate: 5}).derived_stats.aspd
    end
  end

  describe "passive aspd_bonus, int_bonus, and str_bonus" do
    defp learned_skills_stats(learned_skills) do
      %Stats{
        base_stats: %{str: 10, agi: 30, vit: 25, int: 30, dex: 20, luk: 10},
        progression: %{
          base_level: 50,
          job_level: 25,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: learned_skills
        },
        current_state: %{hp: 1, sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }
      |> Calculator.calculate_stats()
    end

    test "a learned aspd_bonus/int_bonus/str_bonus passive reaches derived stats" do
      stub(Catalog, :by_id, fn 9_900_010 -> {:ok, AspdIntPassive.definition()} end)

      stub(Catalog, :passive_module_for, fn :test_aspd_int_passive ->
        {:ok, AspdIntPassive}
      end)

      base = learned_skills_stats(%{})
      boosted = learned_skills_stats(%{9_900_010 => 5})

      # The passive's flat 200 ASPD at level 5 scales by AGI / 200, so the
      # boost lands as exactly the effective AGI.
      agi = Stats.get_effective_stat(base, :agi)

      assert boosted.derived_stats.aspd ==
               mode_value(min(base.derived_stats.aspd + agi, 190), 190)

      assert boosted.derived_stats.aspd > base.derived_stats.aspd
      assert Stats.get_effective_stat(boosted, :int) == Stats.get_effective_stat(base, :int) + 10
      assert Stats.get_effective_stat(boosted, :str) == Stats.get_effective_stat(base, :str) + 5
      assert boosted.combat_stats.atk > base.combat_stats.atk
    end
  end

  describe "SA_ADVANCEDBOOK weapon gating" do
    defp advancedbook_stats(learned_skills, equipped_items) do
      # Renewal AGI 200 makes the flat bonus exact; classic AGI 80 avoids its cap.
      %Stats{
        base_stats: %{str: 10, agi: mode_value(200, 80), vit: 25, int: 30, dex: 20, luk: 10},
        progression: %{
          base_level: 50,
          job_level: 25,
          base_exp: 0,
          job_exp: 0,
          # Sage (job_id 16): the only class with a `book` entry in its base
          # ASPD table, needed to compute ASPD for a book-wielding combatant.
          job_id: 16,
          learned_skills: learned_skills
        },
        current_state: %{hp: 1, sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }
      |> Calculator.calculate_stats(nil, equipped_items)
    end

    @tag game_mode: :renewal
    test "atk_bonus and aspd_bonus apply only with a book, tested both ways" do
      book = %ItemDefinition{
        id: 92_001,
        aegis_name: "test_book",
        name: "Test Book",
        type: :weapon,
        subtype: :book,
        weapon_level: 1
      }

      stub(ItemManagement, :get_item_by_id, fn 92_001 -> {:ok, book} end)

      learned = %{274 => 5}

      fist_no_skill = advancedbook_stats(%{}, [])
      fist_with_skill = advancedbook_stats(learned, [])
      book_no_skill = advancedbook_stats(%{}, [equipped(92_001, @right_hand)])
      book_with_skill = advancedbook_stats(learned, [equipped(92_001, @right_hand)])

      assert fist_with_skill.combat_stats.atk == fist_no_skill.combat_stats.atk
      assert fist_with_skill.derived_stats.aspd == fist_no_skill.derived_stats.aspd

      assert book_with_skill.combat_stats.atk == book_no_skill.combat_stats.atk + 15

      assert book_with_skill.derived_stats.aspd ==
               min(book_no_skill.derived_stats.aspd + 3, 190)

      assert book_with_skill.derived_stats.aspd > book_no_skill.derived_stats.aspd
    end

    @tag game_mode: :pre_renewal
    test "classic gives a book wielder a small attack speed rate and the same ATK" do
      book = %ItemDefinition{
        id: 92_001,
        aegis_name: "test_book",
        name: "Test Book",
        type: :weapon,
        subtype: :book,
        weapon_level: 1
      }

      stub(ItemManagement, :get_item_by_id, fn 92_001 -> {:ok, book} end)

      learned = %{274 => 10}
      book_no_skill = advancedbook_stats(%{}, [equipped(92_001, @right_hand)])
      book_with_skill = advancedbook_stats(learned, [equipped(92_001, @right_hand)])

      assert book_with_skill.combat_stats.atk == book_no_skill.combat_stats.atk + 30
      assert book_with_skill.derived_stats.aspd > book_no_skill.derived_stats.aspd
    end
  end

  describe "SA_DRAGONOLOGY int_bonus" do
    defp dragonology_stats(learned_skills) do
      %Stats{
        base_stats: %{str: 10, agi: 30, vit: 25, int: 30, dex: 20, luk: 10},
        progression: %{
          base_level: 50,
          job_level: 25,
          base_exp: 0,
          job_exp: 0,
          job_id: 0,
          learned_skills: learned_skills
        },
        current_state: %{hp: 1, sp: 1},
        equipment: %Equipment{},
        modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}}
      }
      |> Calculator.calculate_stats()
    end

    test "raises effective INT by (level + 1) / 2, levels 1 and 5" do
      base = dragonology_stats(%{})
      lv1 = dragonology_stats(%{284 => 1})
      lv5 = dragonology_stats(%{284 => 5})

      assert Stats.get_effective_stat(lv1, :int) == Stats.get_effective_stat(base, :int) + 1
      assert Stats.get_effective_stat(lv5, :int) == Stats.get_effective_stat(base, :int) + 3
    end
  end

  describe "status max HP/SP rate modifiers" do
    test "max_hp_rate/max_sp_rate scale the computed max" do
      base = status_stats(%{})
      boosted = status_stats(%{max_hp_rate: 50, max_sp_rate: 50})

      assert boosted.derived_stats.max_hp == trunc(base.derived_stats.max_hp * 150 / 100)
      assert boosted.derived_stats.max_sp == trunc(base.derived_stats.max_sp * 150 / 100)
    end

    test "max HP/SP floor at 1 for an extreme negative rate" do
      reduced = status_stats(%{max_hp_rate: -100, max_sp_rate: -100})

      assert reduced.derived_stats.max_hp == 1
      assert reduced.derived_stats.max_sp == 1
    end

    test "negative rate clamps current HP/SP to the reduced max" do
      base = status_stats(%{})
      full = %{hp: base.derived_stats.max_hp, sp: base.derived_stats.max_sp}
      reduced = status_stats(%{max_hp_rate: -50, max_sp_rate: -50}, full)

      assert reduced.current_state.hp == reduced.derived_stats.max_hp
      assert reduced.current_state.sp == reduced.derived_stats.max_sp
      assert reduced.current_state.hp < base.derived_stats.max_hp
    end

    test "current HP/SP clamp whenever a recomputed maximum is lower" do
      for rates <- [%{}, %{max_hp_rate: 10}] do
        over = status_stats(rates, %{hp: 99_999, sp: 99_999})

        assert over.current_state.hp == over.derived_stats.max_hp
        assert over.current_state.sp == over.derived_stats.max_sp
      end
    end
  end
end
