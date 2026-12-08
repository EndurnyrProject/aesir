defmodule Aesir.ZoneServer.Conventions.TestFilesTest do
  @moduledoc """
  Conventions for test files: factories instead of builders, what an async file may
  not touch, the boot-global map coordinator, sleeping, and deadline assertions.
  """

  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.ConventionScan

  @global_write ~r/\bApplication\.put_env\b|\bSystem\.put_env\b|:persistent_term\.put\b|\.reload(\(\s*\)|\/0)/

  # Legacy violators when the check landed; this list only shrinks.
  @fixture_builder_allowlist [
    "apps/char_server/test/aesir/char_server_test.exs",
    "apps/zone_server/test/aesir/zone_server/guild/manager_test.exs",
    "apps/zone_server/test/aesir/zone_server/guild/progression_test.exs",
    "apps/zone_server/test/aesir/zone_server/guild/relations_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/mechanics/player_formulas_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skill/guild_seam_test.exs",
    "apps/zone_server/test/aesir/zone_server/navigation/portal_graph/builder_test.exs",
    "apps/zone_server/test/aesir/zone_server/npc/mode_gating_integration_test.exs",
    "apps/zone_server/test/aesir/zone_server/party/manager_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/guild_sync_broadcast_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/handlers/guild_handler_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/handlers/party_handler_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/player_session_party_test.exs",
    "apps/zone_server/test/integration/castle_economy_integration_test.exs",
    "apps/zone_server/test/integration/castle_guardians_integration_test.exs",
    "apps/zone_server/test/integration/castle_release_integration_test.exs",
    "apps/zone_server/test/integration/castle_services_integration_test.exs",
    "apps/zone_server/test/integration/getnameditem_integration_test.exs",
    "apps/zone_server/test/integration/guild_alliances_integration_test.exs",
    "apps/zone_server/test/integration/guild_integration_test.exs",
    "apps/zone_server/test/integration/guild_progression_integration_test.exs",
    "apps/zone_server/test/integration/guild_storage_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_ai_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_aoi_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_lifecycle_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_progression_integration_test.exs",
    "apps/zone_server/test/integration/loot_ownership_integration_test.exs",
    "apps/zone_server/test/integration/monk_integration_test.exs",
    "apps/zone_server/test/integration/party_integration_test.exs",
    "apps/zone_server/test/integration/pet_foundation_integration_test.exs",
    "apps/zone_server/test/integration/pet_relationship_integration_test.exs",
    "apps/zone_server/test/integration/priest_redemptio_test.exs",
    "apps/zone_server/test/integration/priest_skills_test.exs",
    "apps/zone_server/test/integration/refine_integration_test.exs",
    "apps/zone_server/test/integration/woe_correctness_integration_test.exs",
    "apps/zone_server/test/integration/woe_siege_integration_test.exs",
    "apps/zone_server/test/mix/tasks/aesir.import.items_test.exs"
  ]

  # Legacy violators when the check landed; this list only shrinks.
  @async_global_write_allowlist [
    "apps/zone_server/test/aesir/zone_server/config_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skill/catalog_discovery_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skill/catalog_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skill/portal_access_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/alchemist/alchemist_summon_skills_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/alchemist/am_acidterror_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/assassin/as_sonicblow_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/monk/mo_tripleattack_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/divest_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/rg_backstap_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/rg_closeconfine_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/rg_compulsion_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/rg_intimidate_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/rg_snatcher_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/rg_tunneldrive_test.exs",
    "apps/zone_server/test/aesir/zone_server/script/dsl_quest_test.exs"
  ]

  # Legacy violators when the check landed; this list only shrinks.
  @global_coordinator_allowlist [
    "apps/zone_server/test/integration/announcement_integration_test.exs",
    "apps/zone_server/test/integration/hunter_talkiebox_integration_test.exs",
    "apps/zone_server/test/integration/hunter_trap_lifecycle_integration_test.exs",
    "apps/zone_server/test/integration/loot_ownership_integration_test.exs"
  ]

  # Legacy violators when the check landed; this list only shrinks.
  @sleep_allowlist [
    "apps/commons/test/aesir/commons/cluster/distributed_test.exs",
    "apps/commons/test/aesir/commons/cluster/entry_test.exs",
    "apps/commons/test/aesir/commons/network/quic_connection_test.exs",
    "apps/commons/test/aesir/commons/utils/server_tick_test.exs",
    "apps/commons/test/aesir/session_manager_test.exs",
    "apps/zone_server/test/aesir/zone_server/character_persistence_test.exs",
    "apps/zone_server/test/aesir/zone_server/gm/commands/item_test.exs",
    "apps/zone_server/test/aesir/zone_server/gm/commands/repairall_test.exs",
    "apps/zone_server/test/aesir/zone_server/gm/commands/zeny_test.exs",
    "apps/zone_server/test/aesir/zone_server/map/boss_reconciliation_test.exs",
    "apps/zone_server/test/aesir/zone_server/map/coordinator_ground_item_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/combat/damage_application_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/combat/target_resolver_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/combat_absorb_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/combat_magic_attack_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/combat_magic_damage_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/alchemist/am_demonstration_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/crusader/cr_autoguard_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/gunslinger/gs_self_buffs_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/gunslinger/gs_spreadattack_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/hunter/ht_trap_integration_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/ninja/nj_huuma_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/ninja/nj_kirikage_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/npc/npc_selfdestruction_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/priest/pr_redemptio_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/rogue/rg_intimidate_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/wizard/wz_frostnova_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/wizard/wz_heavendrive_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/status_effect/absorb_damage_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/status_effect/damage_stage_order_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/status_effect/status_delay_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/woe/damage_settlement_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/woe/emperium_splash_refusal_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/woe/persistence_test.exs",
    "apps/zone_server/test/aesir/zone_server/npc/events_test.exs",
    "apps/zone_server/test/aesir/zone_server/npc/on_init_test.exs",
    "apps/zone_server/test/aesir/zone_server/npc/on_touch_test.exs",
    "apps/zone_server/test/aesir/zone_server/npc/registry_test.exs",
    "apps/zone_server/test/aesir/zone_server/npc/session_test.exs",
    "apps/zone_server/test/aesir/zone_server/script/dsl_events_test.exs",
    "apps/zone_server/test/aesir/zone_server/script/interaction_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/homunculus/visibility_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/knockback_cancel_walk_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/mob/mob_supervisor_hard_ai_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/handlers/npc_interaction_handler_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/handlers/npc_owner_event_handler_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/handlers/npc_timer_handler_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/handlers/skill_handler_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/player_session_linger_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/player_session_test.exs",
    "apps/zone_server/test/aesir/zone_server/unit/player/player_session_vending_test.exs",
    "apps/zone_server/test/aesir/zone_server_test.exs",
    "apps/zone_server/test/integration/alchemist_homunculus_lifecycle_skills_test.exs",
    "apps/zone_server/test/integration/bard_active_skills_integration_test.exs",
    "apps/zone_server/test/integration/blastmine_integration_test.exs",
    "apps/zone_server/test/integration/boss_monster_integration_test.exs",
    "apps/zone_server/test/integration/combat_integration_test.exs",
    "apps/zone_server/test/integration/crusader_mob_cast_test.exs",
    "apps/zone_server/test/integration/dancer_active_skills_test.exs",
    "apps/zone_server/test/integration/equip_drain_splash_test.exs",
    "apps/zone_server/test/integration/experience_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_ai_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_commands_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_lif_skills_test.exs",
    "apps/zone_server/test/integration/homunculus_lifecycle_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_progression_integration_test.exs",
    "apps/zone_server/test/integration/hunter_detecting_integration_test.exs",
    "apps/zone_server/test/integration/hunter_flasher_integration_test.exs",
    "apps/zone_server/test/integration/hunter_phantasmic_integration_test.exs",
    "apps/zone_server/test/integration/hunter_sandman_integration_test.exs",
    "apps/zone_server/test/integration/hunter_talkiebox_integration_test.exs",
    "apps/zone_server/test/integration/logout_integration_test.exs",
    "apps/zone_server/test/integration/loot_ownership_integration_test.exs",
    "apps/zone_server/test/integration/lord_knight_skills_test.exs",
    "apps/zone_server/test/integration/magic_reflect_integration_test.exs",
    "apps/zone_server/test/integration/mob_cast_integration_test.exs",
    "apps/zone_server/test/integration/mob_retarget_integration_test.exs",
    "apps/zone_server/test/integration/monk_integration_test.exs",
    "apps/zone_server/test/integration/monk_session_lifecycle_test.exs",
    "apps/zone_server/test/integration/npc_attached_timer_test.exs",
    "apps/zone_server/test/integration/npc_events_integration_test.exs",
    "apps/zone_server/test/integration/on_hit_status_infliction_integration_test.exs",
    "apps/zone_server/test/integration/on_my_mob_dead_test.exs",
    "apps/zone_server/test/integration/paladin_skills_test.exs",
    "apps/zone_server/test/integration/pre_re_performance_fields_integration_test.exs",
    "apps/zone_server/test/integration/short_weapon_damage_return_integration_test.exs",
    "apps/zone_server/test/integration/skill_target_visibility_parity_test.exs",
    "apps/zone_server/test/integration/view_palette_test.exs",
    "apps/zone_server/test/integration/wink_charm_integration_test.exs"
  ]

  # Legacy violators when the check landed; this list only shrinks.
  @drifting_deadline_allowlist [
    "apps/zone_server/test/aesir/zone_server/mmo/skills/assassin/as_cloaking_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/assassin/as_enchantpoison_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/skills/assassin/as_grimtooth_test.exs",
    "apps/zone_server/test/aesir/zone_server/mmo/status_effect/devotion_mirror_test.exs",
    "apps/zone_server/test/integration/assassin_status_lifecycle_integration_test.exs",
    "apps/zone_server/test/integration/homunculus_filir_skills_test.exs",
    "apps/zone_server/test/integration/homunculus_lif_skills_test.exs",
    "apps/zone_server/test/integration/hunter_flasher_integration_test.exs"
  ]

  setup_all do
    %{sources: ConventionScan.test_sources()}
  end

  test "test files build fixtures with factories, not *_fixture functions", %{sources: sources} do
    sources
    |> with_suffix("_test.exs")
    |> paths_matching(~r/^\s*defp?\s+\w+_fixture\b/m)
    |> ConventionScan.assert_allowlisted(
      @fixture_builder_allowlist,
      "Build rows with Aesir.Factory and structs with Aesir.ZoneServer.Factory"
    )
  end

  test "async files do not write global state", %{sources: sources} do
    violators =
      for {path, code} <- with_suffix(sources, ".exs"),
          ConventionScan.async?(code),
          code =~ @global_write,
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      @async_global_write_allowlist,
      "Env, :persistent_term and catalog reload writes need an async: false file"
    )
  end

  test "schema changes run only in sync files", %{sources: sources} do
    violators =
      for {path, code} <- with_suffix(sources, ".exs"),
          ConventionScan.async?(code),
          code =~ ~r/\bALTER\s+(TABLE|SEQUENCE)\b/i,
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      [],
      "ALTER TABLE/SEQUENCE locks the table for every concurrent sandbox; use async: false"
    )
  end

  test "tests do not reach the boot-global map coordinator", %{sources: sources} do
    sources
    |> paths_matching(~r/\bMapManager\.get_coordinator\b|\bensure_coordinator\b/)
    |> ConventionScan.assert_allowlisted(
      @global_coordinator_allowlist,
      "Start a per-test map with start_per_test_map/1 instead"
    )
  end

  test "tests wait with assert_eventually or eventually, not by sleeping", %{sources: sources} do
    sources
    |> with_suffix(".exs")
    |> paths_matching(~r/\bProcess\.sleep\b/)
    |> ConventionScan.assert_allowlisted(
      @sleep_allowlist,
      "Use assert_eventually/eventually or a message instead of sleeping"
    )
  end

  test "deadline assertions bracket the call instead of subtracting the current time",
       %{sources: sources} do
    sources
    |> with_suffix(".exs")
    |> paths_matching(
      ~r/\bassert_in_delta\(?\s*[\w.]*expires_at\s*-\s*(System\.monotonic_time\b|now\b)/
    )
    |> ConventionScan.assert_allowlisted(
      @drifting_deadline_allowlist,
      "Assert expires_at between before + d and after + d around the call"
    )
  end

  defp with_suffix(sources, suffix) do
    Enum.filter(sources, fn {path, _code} -> String.ends_with?(path, suffix) end)
  end

  defp paths_matching(sources, pattern) do
    for {path, code} <- sources, code =~ pattern, do: path
  end
end
