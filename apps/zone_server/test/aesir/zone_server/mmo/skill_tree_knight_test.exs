defmodule Aesir.ZoneServer.Mmo.SkillTreeKnightTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Aesir.ZoneServer.Mmo.DataLoader
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Grant
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  @canonical_entries MapSet.new([
                       {"KN_SPEARMASTERY", 10, []},
                       {"KN_PIERCE", 10, [{"KN_SPEARMASTERY", 1}]},
                       {"KN_SPEARSTAB", 10, [{"KN_PIERCE", 5}]},
                       {"KN_SPEARBOOMERANG", 5, [{"KN_PIERCE", 3}]},
                       {"KN_RIDING", 1, [{"SM_ENDURE", 1}]},
                       {"KN_CAVALIERMASTERY", 5, [{"KN_RIDING", 1}]},
                       {"KN_BRANDISHSPEAR", 10, [{"KN_RIDING", 1}, {"KN_SPEARSTAB", 3}]},
                       {"KN_TWOHANDQUICKEN", 10, [{"SM_TWOHAND", 1}]},
                       {"KN_AUTOCOUNTER", 5, [{"SM_TWOHAND", 1}]},
                       {"KN_BOWLINGBASH", 10,
                        [
                          {"SM_BASH", 10},
                          {"SM_MAGNUM", 3},
                          {"SM_TWOHAND", 5},
                          {"KN_TWOHANDQUICKEN", 10},
                          {"KN_AUTOCOUNTER", 5}
                        ]}
                     ])

  @knight_entries @canonical_entries
                  |> MapSet.put({"KN_CHARGEATK", 1, []})
                  |> MapSet.put({"KN_ONEHAND", 1, [{"KN_TWOHANDQUICKEN", 10}]})

  @learning_order [
    {:kn_spearmastery, 10},
    {:kn_pierce, 10},
    {:kn_spearstab, 10},
    {:kn_spearboomerang, 5},
    {:kn_riding, 1},
    {:kn_cavaliermastery, 5},
    {:kn_brandishspear, 10},
    {:kn_twohandquicken, 10},
    {:kn_autocounter, 5},
    {:kn_bowlingbash, 10}
  ]

  test "knight.yml contains exactly the normal Renewal Knight entries" do
    assert MapSet.new(normalized_entries()) == @knight_entries
  end

  test "every Knight entry and prerequisite resolves without a loader drop" do
    expected_entries = expected_entries()

    names =
      expected_entries
      |> Enum.flat_map(fn {name, _max_level, requires} ->
        [name | Enum.map(requires, &elem(&1, 0))]
      end)
      |> Enum.uniq()

    for name <- names do
      assert {:ok, _definition} = Catalog.by_name(atomize(name)), "#{name} is not catalogued"
    end

    log = capture_log(&SkillTree.reload/0)

    for {name, _max_level, _requires} <- expected_entries do
      refute log =~ ~s(references unimplemented skill "#{name}")
    end

    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    assert length(knight_owned_entries(knight_id)) == MapSet.size(expected_entries)
  end

  test "runtime entries preserve every canonical maximum and prerequisite edge" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)

    resolved =
      knight_id
      |> knight_owned_entries()
      |> Enum.map(fn entry ->
        requires =
          Enum.map(entry.requires, fn {skill_id, level} -> {catalog_name(skill_id), level} end)

        {catalog_name(entry.skill_id), entry.max_level, requires}
      end)
      |> MapSet.new()

    assert resolved == expected_entries()
  end

  test "a link lends One-Hand Quicken only with Two-Hand Quicken 10, and points cannot buy it" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    one_hand = catalog_id(:kn_onehand)
    two_hand = catalog_id(:kn_twohandquicken)

    progression =
      knight_progression(knight_id, skill_point: 1, learned_skills: %{two_hand => 10})

    almost_ready = put_in(progression.learned_skills[two_hand], 9)

    assert SkillTree.link_tree(progression, nil) == %{}
    refute Map.has_key?(SkillTree.link_tree(almost_ready, :knight), one_hand)
    assert %{^one_hand => 1} = SkillTree.link_tree(progression, :knight)
    refute Enum.any?(SkillTree.available_for(progression), &(&1.skill_id == one_hand))
    assert {:error, :not_in_tree} = SkillTree.learn(progression, one_hand)
  end

  test "Knight inherits every resolved Swordman entry" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    {:ok, swordman_id} = AvailableJobs.job_name_to_id(:swordman)
    knight_tree = SkillTree.tree_for(knight_id)

    for {skill_id, parent_entry} <- SkillTree.tree_for(swordman_id) do
      assert knight_tree[skill_id].owner_job_id == parent_entry.owner_job_id
    end

    for {name, _max_level} <- @learning_order do
      assert knight_tree[catalog_id(name)].owner_job_id == knight_id
    end
  end

  test "Charge Attack is a permanent grant, not ordinary point learning" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    tree = SkillTree.tree_for(knight_id)

    chargeatk_id = catalog_id(:kn_chargeatk)
    assert {:ok, definition} = Catalog.by_id(chargeatk_id)
    assert definition.quest_skill
    assert definition.quest_owner_job == :knight
    assert Map.has_key?(tree, chargeatk_id)

    progression = knight_progression(knight_id, skill_point: 1)

    assert {:error, :not_in_tree} = SkillTree.can_learn(progression, chargeatk_id)
    assert {:ok, %{^chargeatk_id => 1}} = Grant.grant(%{}, chargeatk_id, 1)
  end

  test "a Knight can learn exactly the 10 tree skills after canonical prerequisites and cannot exceed any max level" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    total_points = @learning_order |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    progression =
      knight_progression(knight_id,
        skill_point: total_points,
        learned_skills: %{
          catalog_id(:sm_bash) => 10,
          catalog_id(:sm_magnum) => 3,
          catalog_id(:sm_twohand) => 5,
          catalog_id(:sm_endure) => 1
        }
      )

    final =
      Enum.reduce(@learning_order, progression, fn {name, max_level}, acc ->
        Enum.reduce(1..max_level, acc, fn expected_level, inner ->
          assert {:ok, updated} = SkillTree.learn(inner, catalog_id(name))
          assert updated.learned_skills[catalog_id(name)] == expected_level
          updated
        end)
      end)

    assert final.skill_point == 0

    assert map_size(final.learned_skills) ==
             length(@learning_order) + map_size(progression.learned_skills)

    for {name, max_level} <- @learning_order do
      assert final.learned_skills[catalog_id(name)] == max_level

      over_cap = %{final | skill_point: final.skill_point + 1}
      assert {:error, :max_level} = SkillTree.learn(over_cap, catalog_id(name))
    end
  end

  test "cannot learn KN_PIERCE without KN_SPEARMASTERY" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    progression = knight_progression(knight_id, skill_point: 1)

    assert {:error, :missing_prerequisite} =
             SkillTree.can_learn(progression, catalog_id(:kn_pierce))
  end

  test "cannot learn KN_BOWLINGBASH missing any single one of its five prerequisites" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    bowlingbash_id = catalog_id(:kn_bowlingbash)

    full_prereqs = %{
      catalog_id(:sm_bash) => 10,
      catalog_id(:sm_magnum) => 3,
      catalog_id(:sm_twohand) => 5,
      catalog_id(:kn_twohandquicken) => 10,
      catalog_id(:kn_autocounter) => 5
    }

    progression =
      knight_progression(knight_id,
        skill_point: 1,
        learned_skills: Map.put(full_prereqs, catalog_id(:sm_endure), 1)
      )

    for {dropped_id, _level} <- full_prereqs do
      partial = %{
        progression
        | learned_skills: Map.delete(progression.learned_skills, dropped_id)
      }

      assert {:error, :missing_prerequisite} = SkillTree.can_learn(partial, bowlingbash_id)
    end

    assert :ok = SkillTree.can_learn(progression, bowlingbash_id)
  end

  test "SM_BASH remains learnable as a Knight (inheritance intact)" do
    {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
    progression = knight_progression(knight_id, skill_point: 1)

    assert :ok = SkillTree.can_learn(progression, catalog_id(:sm_bash))
  end

  defp normalized_entries do
    path = Path.join(Application.app_dir(:zone_server, "priv/db/re/skill_tree"), "skill_tree.yml")
    rows = DataLoader.parse_file(path)
    %{"job" => "knight", "tree" => tree} = Enum.find(rows, &(&1["job"] == "knight"))

    Enum.map(tree, fn entry ->
      requires = Enum.map(Map.get(entry, "requires", []), &{&1["name"], &1["level"]})
      {entry["name"], entry["max_level"], requires}
    end)
  end

  defp expected_entries, do: @knight_entries

  defp knight_owned_entries(knight_id) do
    knight_id
    |> SkillTree.tree_for()
    |> Map.values()
    |> Enum.filter(&(&1.owner_job_id == knight_id))
  end

  defp knight_progression(knight_id, attrs) do
    {learned, attrs} = Keyword.pop(attrs, :learned_skills, %{})

    prior_ranks = %{
      catalog_id(:nv_basic) => 9,
      catalog_id(:sm_sword) => 10,
      catalog_id(:sm_recovery) => 10,
      catalog_id(:sm_provoke) => 10,
      catalog_id(:sm_endure) => 9
    }

    Map.merge(
      %PlayerProgression{
        base_level: 99,
        job_level: 50,
        base_exp: 0,
        job_exp: 0,
        job_id: knight_id,
        skill_point: 0,
        status_point: 0,
        job_change_levels: %{"second" => 40},
        learned_skills: Map.merge(prior_ranks, learned)
      },
      Map.new(attrs)
    )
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
