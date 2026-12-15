defmodule Aesir.ZoneServer.Mmo.SkillTreeHunterTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Aesir.ZoneServer.Mmo.DataLoader
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Grant
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  @hunter_entries MapSet.new([
                    {"HT_SKIDTRAP", 5, []},
                    {"HT_LANDMINE", 5, []},
                    {"HT_ANKLESNARE", 5, [{"HT_SKIDTRAP", 1}]},
                    {"HT_FLASHER", 5, [{"HT_SKIDTRAP", 1}]},
                    {"HT_SHOCKWAVE", 5, [{"HT_ANKLESNARE", 1}]},
                    {"HT_SANDMAN", 5, [{"HT_FLASHER", 1}]},
                    {"HT_FREEZINGTRAP", 5, [{"HT_FLASHER", 1}]},
                    {"HT_BLASTMINE", 5,
                     [{"HT_LANDMINE", 1}, {"HT_SANDMAN", 1}, {"HT_FREEZINGTRAP", 1}]},
                    {"HT_CLAYMORETRAP", 5, [{"HT_SHOCKWAVE", 1}, {"HT_BLASTMINE", 1}]},
                    {"HT_REMOVETRAP", 1, [{"HT_LANDMINE", 1}]},
                    {"HT_TALKIEBOX", 1, [{"HT_SHOCKWAVE", 1}, {"HT_REMOVETRAP", 1}]},
                    {"HT_BEASTBANE", 10, []},
                    {"HT_FALCON", 1, [{"HT_BEASTBANE", 1}]},
                    {"HT_BLITZBEAT", 5, [{"HT_FALCON", 1}]},
                    {"HT_STEELCROW", 10, [{"HT_BLITZBEAT", 5}]},
                    {"HT_DETECTING", 4, [{"AC_CONCENTRATION", 1}, {"HT_FALCON", 1}]},
                    {"HT_SPRINGTRAP", 5, [{"HT_REMOVETRAP", 1}, {"HT_FALCON", 1}]}
                  ])

  @classic_entries MapSet.put(@hunter_entries, {"HT_PHANTASMIC", 1, []})

  # HT_POWER has no compiled module (permanently deferred, like Sage's
  # SA_ABRACADABRA): rAthena's raw db lists it in the Hunter tree, but
  # SkillTree drops it at load, so it never reaches the resolved tree and
  # must not be part of @classic_entries (the resolved-tree expectation).
  @raw_entries MapSet.put(@classic_entries, {"HT_POWER", 1, [{"AC_DOUBLE", 10}]})

  test "Hunter YAML declares only the approved canonical entries" do
    assert MapSet.size(@hunter_entries) == 17
    assert normalized_entry_set(normalized_entries()) == normalized_entry_set(@raw_entries)
  end

  test "Hunter resolves its selected skills and inherits Novice and Archer entries" do
    {:ok, hunter_id} = AvailableJobs.job_name_to_id(:hunter)
    {:ok, novice_id} = AvailableJobs.job_name_to_id(:novice)
    {:ok, archer_id} = AvailableJobs.job_name_to_id(:archer)
    hunter_tree = SkillTree.tree_for(hunter_id)

    inherited_ids =
      for parent_id <- [novice_id, archer_id],
          {skill_id, parent_entry} <- inherited_entries(parent_id) do
        assert Map.fetch!(hunter_tree, skill_id) == parent_entry
        assert Map.fetch!(hunter_tree, skill_id).owner_job_id == parent_entry.owner_job_id
        skill_id
      end

    owned = hunter_owned_entries(hunter_id)
    expected = expected_entries()

    assert normalized_entry_set(owned) == normalized_entry_set(expected)
    assert length(owned) == MapSet.size(expected)
    assert map_size(hunter_tree) == MapSet.size(expected) + length(Enum.uniq(inherited_ids))

    log = capture_log(&SkillTree.reload/0)

    for {name, _max_level, _requires} <- expected do
      assert {:ok, _definition} = Catalog.by_name(atomize(name))
      refute log =~ ~s(references unimplemented skill "#{name}")
    end
  end

  test "every canonical entry opens exactly on its own prerequisite set" do
    {:ok, hunter_id} = AvailableJobs.job_name_to_id(:hunter)

    for {name, _max_level, requires} <- @hunter_entries do
      skill_id = catalog_id(atomize(name))
      satisfied = Map.new(requires, fn {req, level} -> {catalog_id(atomize(req)), level} end)

      assert SkillTree.can_learn(hunter_progression(hunter_id, satisfied), skill_id) == :ok,
             "#{name} should be learnable with its full prerequisite set"

      for dropped <- Map.keys(satisfied) do
        partial = Map.delete(satisfied, dropped)

        assert SkillTree.can_learn(hunter_progression(hunter_id, partial), skill_id) ==
                 {:error, :missing_prerequisite},
               "#{name} should stay gated without every prerequisite"
      end
    end
  end

  test "Hunter prerequisite gates match the approved branch" do
    {:ok, hunter_id} = AvailableJobs.job_name_to_id(:hunter)
    progression = hunter_progression(hunter_id)

    assert :ok = SkillTree.can_learn(progression, catalog_id(:ht_landmine))
    assert :ok = SkillTree.can_learn(progression, catalog_id(:ht_skidtrap))
    assert :ok = SkillTree.can_learn(progression, catalog_id(:ht_beastbane))

    assert {:error, :missing_prerequisite} =
             SkillTree.can_learn(progression, catalog_id(:ht_falcon))

    assert :ok =
             SkillTree.can_learn(
               hunter_progression(hunter_id, %{catalog_id(:ht_beastbane) => 1}),
               catalog_id(:ht_falcon)
             )

    assert {:error, :missing_prerequisite} =
             SkillTree.can_learn(progression, catalog_id(:ht_blitzbeat))

    assert {:error, :missing_prerequisite} =
             SkillTree.can_learn(
               progression,
               catalog_id(:ht_steelcrow)
             )

    assert :ok =
             SkillTree.can_learn(
               hunter_progression(hunter_id, %{catalog_id(:ht_blitzbeat) => 5}),
               catalog_id(:ht_steelcrow)
             )

    assert {:error, :missing_prerequisite} =
             SkillTree.can_learn(
               hunter_progression(hunter_id, %{catalog_id(:ac_concentration) => 1}),
               catalog_id(:ht_detecting)
             )

    assert :ok =
             SkillTree.can_learn(
               hunter_progression(hunter_id, %{
                 catalog_id(:ac_concentration) => 1,
                 catalog_id(:ht_falcon) => 1
               }),
               catalog_id(:ht_detecting)
             )

    assert {:error, :missing_prerequisite} =
             SkillTree.can_learn(progression, catalog_id(:ht_removetrap))

    assert :ok =
             SkillTree.can_learn(
               hunter_progression(hunter_id, %{catalog_id(:ht_landmine) => 1}),
               catalog_id(:ht_removetrap)
             )

    assert {:error, :missing_prerequisite} =
             SkillTree.can_learn(
               hunter_progression(hunter_id, %{catalog_id(:ht_removetrap) => 1}),
               catalog_id(:ht_springtrap)
             )

    assert :ok =
             SkillTree.can_learn(
               hunter_progression(hunter_id, %{
                 catalog_id(:ht_removetrap) => 1,
                 catalog_id(:ht_falcon) => 1
               }),
               catalog_id(:ht_springtrap)
             )
  end

  test "Phantasmic Arrow is a permanent grant, not ordinary Hunter learning" do
    {:ok, hunter_id} = AvailableJobs.job_name_to_id(:hunter)
    phantasmic = catalog_id(:ht_phantasmic)
    tree = SkillTree.tree_for(hunter_id)

    assert {:ok, definition} = Catalog.by_id(phantasmic)
    assert definition.quest_skill
    assert definition.quest_owner_job == :hunter
    assert Map.has_key?(tree, phantasmic)
    assert {:error, :not_in_tree} = SkillTree.can_learn(hunter_progression(hunter_id), phantasmic)
    assert {:ok, %{^phantasmic => 1}} = Grant.grant(%{}, phantasmic, 1)
  end

  defp expected_entries, do: @classic_entries

  defp inherited_entries(parent_id) do
    parent_id
    |> SkillTree.tree_for()
    |> Map.delete(catalog_id(:nv_trickdead))
  end

  defp normalized_entry_set(entries) do
    entries
    |> Enum.map(fn {name, max_level, requires} ->
      {name, max_level, MapSet.new(requires)}
    end)
    |> MapSet.new()
  end

  defp normalized_entries do
    path = Path.join(Application.app_dir(:zone_server, "priv/db/re/skill_tree"), "skill_tree.yml")
    rows = DataLoader.parse_file(path)
    %{"job" => "hunter", "tree" => tree} = Enum.find(rows, &(&1["job"] == "hunter"))

    Enum.map(tree, fn entry ->
      requires = Enum.map(Map.get(entry, "requires", []), &{&1["name"], &1["level"]})
      {entry["name"], entry["max_level"], requires}
    end)
  end

  defp hunter_owned_entries(hunter_id) do
    hunter_id
    |> SkillTree.tree_for()
    |> Map.values()
    |> Enum.filter(&(&1.owner_job_id == hunter_id))
    |> Enum.map(fn entry ->
      requires =
        Enum.map(entry.requires, fn {skill_id, level} -> {catalog_name(skill_id), level} end)

      {catalog_name(entry.skill_id), entry.max_level, requires}
    end)
  end

  defp hunter_progression(hunter_id, learned \\ %{}) do
    prior_ranks = %{
      catalog_id(:nv_basic) => 9,
      catalog_id(:ac_owl) => 10,
      catalog_id(:ac_vulture) => 10,
      catalog_id(:ac_double) => 10,
      catalog_id(:ac_shower) => 9
    }

    %PlayerProgression{
      base_level: 99,
      job_level: 50,
      base_exp: 0,
      job_exp: 0,
      job_id: hunter_id,
      skill_point: 99,
      status_point: 0,
      job_change_levels: %{"second" => 40},
      learned_skills: Map.merge(prior_ranks, learned)
    }
  end

  defp catalog_name(skill_id) do
    {:ok, definition} = Catalog.by_id(skill_id)
    definition.name |> Atom.to_string() |> String.upcase()
  end

  defp catalog_id(name) do
    {:ok, definition} = Catalog.by_name(name)
    definition.id
  end

  defp atomize(name), do: name |> String.downcase() |> String.to_atom()
end
