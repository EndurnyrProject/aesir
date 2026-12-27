defmodule Aesir.ZoneServer.Mmo.SoulLinkTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusStorage

  # Each class link with its skill ID and every version of its class: the job,
  # its transcendent and baby forms, and the third and fourth jobs above them.
  @class_links [
    {:alchemist, 445, ~w(alchemist creator baby_alchemist genetic genetic_t baby_genetic biolo)a},
    {:monk, 447, ~w(monk champion baby_monk sura sura_t baby_sura inquisitor)a},
    {:star_gladiator, 448,
     ~w(star_gladiator star_gladiator2 baby_star_gladiator baby_star_gladiator2
        star_emperor baby_star_emperor sky_emperor)a},
    {:sage, 449,
     ~w(sage professor baby_sage sorcerer sorcerer_t baby_sorcerer elemental_master)a},
    {:crusader, 450,
     ~w(crusader paladin baby_crusader royal_guard royal_guard_t baby_royal_guard imperial_guard)a},
    {:super_novice, 451, ~w(super_novice super_baby super_novice_e super_baby_e hyper_novice)a},
    {:knight, 452,
     ~w(knight lord_knight baby_knight rune_knight rune_knight_t baby_rune_knight dragon_knight)a},
    {:wizard, 453, ~w(wizard high_wizard baby_wizard warlock warlock_t baby_warlock arch_mage)a},
    {:priest, 454,
     ~w(priest high_priest baby_priest arch_bishop arch_bishop_t baby_arch_bishop cardinal)a},
    {:bard_dancer, 455,
     ~w(bard dancer clown gypsy baby_bard baby_dancer minstrel wanderer minstrel_t wanderer_t
        baby_minstrel baby_wanderer troubadour trouvere)a},
    {:rogue, 456,
     ~w(rogue stalker baby_rogue shadow_chaser shadow_chaser_t baby_shadow_chaser abyss_chaser)a},
    {:assassin, 457, ~w(assassin assassin_cross baby_assassin guillotine_cross guillotine_cross_t
        baby_guillotine_cross shadow_cross)a},
    {:blacksmith, 458,
     ~w(blacksmith whitesmith baby_blacksmith mechanic mechanic_t baby_mechanic meister)a},
    {:hunter, 460, ~w(hunter sniper baby_hunter ranger ranger_t baby_ranger windhawk)a},
    {:soul_linker, 461,
     ~w(soul_linker baby_soul_linker soul_reaper baby_soul_reaper soul_ascetic)a}
  ]

  @high_first_jobs ~w(swordman_high mage_high archer_high acolyte_high merchant_high thief_high)a

  setup :setup_ets_tables

  test "a class link fits every version of its class and no other job, at any level" do
    for {link, skill_id, jobs} <- @class_links do
      assert SoulLink.skill_id(link) == skill_id
      assert SoulLink.from_skill(skill_id) == {:ok, link}
      assert fitting_jobs(link, 1) == Enum.sort(jobs)
      assert fitting_jobs(link, 99) == Enum.sort(jobs)
    end
  end

  test "Rebirth fits only the six High first jobs below base level 70" do
    assert SoulLink.skill_id(:rebirth) == 494
    assert SoulLink.from_skill(494) == {:ok, :rebirth}
    assert fitting_jobs(:rebirth, 69) == Enum.sort(@high_first_jobs)
    assert fitting_jobs(:rebirth, 70) == []
  end

  test "a skill that is no link names none" do
    # Aid Berserk Potion and Full Adrenaline Rush sit between the link IDs.
    assert SoulLink.from_skill(446) == :error
    assert SoulLink.from_skill(459) == :error
  end

  test "only a linked player holds a link" do
    :ok = StatusStorage.apply_status(:player, 1, :sc_spirit, val1: 5, val2: 452)
    :ok = StatusStorage.apply_status(:mob, 1, :sc_spirit, val1: 5, val2: 452)

    assert SoulLink.held({:player, 1}) == :knight
    assert SoulLink.held?({:player, 1}, :knight)
    refute SoulLink.held?({:player, 1}, :wizard)

    assert SoulLink.held({:player, 2}) == nil
    refute SoulLink.held?({:player, 2}, :knight)
    assert SoulLink.held({:mob, 1}) == nil
  end

  defp fitting_jobs(link, base_level) do
    names =
      for job_id <- AvailableJobs.ids(), SoulLink.fits?(link, job_id, base_level) do
        {:ok, name} = AvailableJobs.job_id_to_name(job_id)
        name
      end

    Enum.sort(names)
  end
end
