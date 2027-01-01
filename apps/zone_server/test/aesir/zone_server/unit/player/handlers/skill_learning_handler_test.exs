defmodule Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandlerTest do
  use ExUnit.Case, async: false
  import Mimic

  alias Aesir.Commons.StatusParams
  alias Aesir.Net.LearnSkill
  alias Aesir.Net.LearnSkillResult
  alias Aesir.Net.SkillList
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Player.Handlers.MountHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    StatusStorage.remove_status(:player, 1000, :sc_riding)
    on_exit(fn -> StatusStorage.remove_status(:player, 1000, :sc_riding) end)
    :ok
  end

  {:ok, swordman_id} = AvailableJobs.job_name_to_id(:swordman)
  @swordman_id swordman_id

  {:ok, wizard_id} = AvailableJobs.job_name_to_id(:wizard)
  @wizard_id wizard_id

  defp catalog_id(name) do
    {:ok, definition} = Catalog.by_name(name)
    definition.id
  end

  defp swordman_state(skill_point, learned_skills) do
    player_state(@swordman_id, skill_point, learned_skills)
  end

  defp wizard_state do
    mage = %{1 => 9, 9 => 10, 11 => 10, 14 => 9, 19 => 10, 20 => 10}
    player_state(@wizard_id, 1, mage)
  end

  defp player_state(job_id, skill_point, learned_skills) do
    base = PlayerState.new(character())

    stats =
      base.stats
      |> put_in([Access.key!(:progression), Access.key!(:job_id)], job_id)
      |> put_in([Access.key!(:progression), Access.key!(:skill_point)], skill_point)
      |> put_in([Access.key!(:progression), Access.key!(:learned_skills)], learned_skills)

    %{connection_pid: self(), game_state: %{base | stats: stats}}
  end

  defp character do
    %Aesir.Commons.Models.Character{
      id: 1000,
      account_id: 2000,
      name: "Swordy",
      last_map: "prontera",
      last_x: 150,
      last_y: 150,
      sex: "M",
      hair: 1,
      hair_color: 0,
      clothes_color: 0,
      head_mid: 0,
      head_bottom: 0,
      robe: 0,
      str: 10,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 50,
      job_level: 50,
      class: 1
    }
  end

  describe "handle_learn_skill/2 valid request" do
    test "decrements the point, raises the level, persists, and syncs the list + skill_point" do
      sword_id = catalog_id(:sm_sword)
      state = swordman_state(3, %{1 => 9, sword_id => 2})
      test_pid = self()

      stub(Calculator, :calculate_stats, fn stats, 1000 -> stats end)

      stub(UnitRegistry, :update_unit_state, fn :player, 1000, game_state ->
        send(test_pid, {:registry_updated, game_state})
        :ok
      end)

      reject(&Manager.sync_member/3)
      stub(StatusSync, :send_params, fn _conn, _params -> :ok end)

      expect(CharacterPersistence, :update_character, fn 1000, attrs, async: true ->
        assert_received {:registry_updated, _game_state}
        send(test_pid, {:persisted, attrs})
        {:ok, %{}}
      end)

      expect(StatusSync, :send_params, fn _conn, params ->
        assert params == %{StatusParams.skill_point() => 2}
        :ok
      end)

      assert {:noreply, new_state} =
               SkillLearningHandler.handle_learn_skill(sword_id, state)

      assert new_state.game_state.stats.progression.skill_point == 2
      assert new_state.game_state.stats.progression.learned_skills[sword_id] == 3

      stats = new_state.game_state.stats
      assert_received {:persisted, attrs}

      assert attrs == %{
               learned_skills: %{"1" => 9, Integer.to_string(sword_id) => 3},
               skill_point: 2,
               hp: stats.current_state.hp,
               max_hp: stats.derived_stats.max_hp,
               sp: stats.current_state.sp,
               max_sp: stats.derived_stats.max_sp,
               ap: stats.current_state.ap,
               max_ap: stats.derived_stats.max_ap
             }

      assert_received {:send, :bulk, {:skill_list, %SkillList{}}}
    end

    test "publishes party-visible maxima changed by learned-skill recalculation" do
      sword_id = catalog_id(:sm_sword)
      state = swordman_state(1, %{1 => 9})
      game_state = %{state.game_state | party_id: 7}
      state = %{state | game_state: game_state}
      max_hp = game_state.stats.derived_stats.max_hp + 100

      stub(Calculator, :calculate_stats, fn stats, 1000 ->
        derived = %{stats.derived_stats | max_hp: max_hp}
        %{stats | derived_stats: derived}
      end)

      stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)
      stub(StatusSync, :send_params, fn _conn, _params -> :ok end)
      stub(CharacterPersistence, :update_character, fn 1000, _attrs, _opts -> {:ok, %{}} end)

      expect(Manager, :sync_member, fn 7, 1000, member ->
        assert %Member{char_id: 1000, max_hp: ^max_hp, online: true} = member
        {:ok, %{}}
      end)

      assert {:noreply, _new_state} =
               SkillLearningHandler.handle_learn_skill(sword_id, state)
    end
  end

  describe "handle_learn_skill/2 invalid request" do
    test "sends LearnSkillResult{ok: false}, spends no point, leaves state unchanged" do
      sword_id = catalog_id(:sm_sword)
      state = swordman_state(0, %{1 => 9})

      reject(&CharacterPersistence.update_character/3)

      assert {:noreply, ^state} = SkillLearningHandler.handle_learn_skill(sword_id, state)

      assert_received {:send, :gameplay,
                       {:learn_skill_result,
                        %LearnSkillResult{skill_id: ^sword_id, ok: false, reason: 2}}}
    end

    test "rejects the Sight Blaster permanent grant from ordinary learning" do
      state = wizard_state()
      skill_id = catalog_id(:wz_sightblaster)

      reject(&CharacterPersistence.update_character/3)

      assert {:noreply, ^state} = SkillLearningHandler.handle_learn_skill(skill_id, state)

      assert_received {:send, :gameplay,
                       {:learn_skill_result,
                        %LearnSkillResult{skill_id: ^skill_id, ok: false, reason: 1}}}
    end

    test "drops a raise while worn equipment grants the skill, even at a lower level" do
      sword_id = catalog_id(:sm_sword)
      state = swordman_state(3, %{1 => 9, sword_id => 3})
      state = put_in(state.game_state.stats.granted_skills, %{sword_id => 1})

      reject(&CharacterPersistence.update_character/3)

      assert {:noreply, ^state} = SkillLearningHandler.handle_learn_skill(sword_id, state)
      refute_received {:send, _channel, _message}
    end

    test "learns Estimation from the Wizard tree" do
      state = wizard_state()
      skill_id = catalog_id(:wz_estimation)

      stub(Calculator, :calculate_stats, fn stats, 1000 -> stats end)
      stub(UnitRegistry, :update_unit_state, fn :player, 1000, _game_state -> :ok end)
      stub(StatusSync, :send_params, fn _connection_pid, _params -> :ok end)

      expect(CharacterPersistence, :update_character, fn 1000, attrs, async: true ->
        assert attrs.skill_point == 0
        assert attrs.learned_skills[Integer.to_string(skill_id)] == 1

        assert Map.delete(attrs.learned_skills, Integer.to_string(skill_id)) ==
                 Learned.dump(state.game_state.stats.progression.learned_skills)

        {:ok, %{}}
      end)

      assert {:noreply, new_state} =
               SkillLearningHandler.handle_learn_skill(skill_id, state)

      progression = new_state.game_state.stats.progression
      assert progression.skill_point == 0
      assert progression.learned_skills[skill_id] == 1
      assert_received {:send, :bulk, {:skill_list, %SkillList{}}}
    end
  end

  describe "handle_learn_skill/2 recalculates derived stats" do
    test "learning SM_SWORD with a sword equipped raises ATK" do
      sword_id = catalog_id(:sm_sword)

      stub(ItemManagement, :get_item_by_id, fn _nameid ->
        {:ok,
         %ItemDefinition{
           id: 1101,
           aegis_name: "Sword",
           name: "Sword",
           type: :weapon,
           subtype: :one_handed_sword
         }}
      end)

      stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)
      stub(StatusSync, :send_params, fn _conn, _params -> :ok end)
      stub(CharacterPersistence, :update_character, fn 1000, _attrs, _opts -> {:ok, %{}} end)

      base = swordman_state(1, %{1 => 9})

      game_state =
        put_in(
          base.game_state,
          [Access.key!(:stats), Access.key!(:equipment), Access.key!(:right_hand)],
          1101
        )

      state = %{base | game_state: game_state}

      atk_before = state.game_state.stats.combat_stats.atk

      assert {:noreply, new_state} =
               SkillLearningHandler.handle_learn_skill(sword_id, state)

      assert new_state.game_state.stats.combat_stats.atk > atk_before
    end
  end

  describe "handle_learn_skill/2 riding ASPD recompute" do
    setup do
      stub(UnitRegistry, :get_unit_info, fn :player, 1000 ->
        {:ok,
         %{
           unit_id: 1000,
           unit_type: :player,
           race: :human,
           element: :neutral,
           element_level: 1,
           boss_flag: false,
           size: :medium,
           stats: %{level: 50, base_level: 50, str: 10, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}
         }}
      end)

      stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)
      stub(StatusSync, :send_params, fn _conn, _params -> :ok end)
      stub(CharacterPersistence, :update_character, fn 1000, _attrs, _opts -> {:ok, %{}} end)

      :ok
    end

    test "learning KN_CAVALIERMASTERY while mounted shrinks the SC_RIDING ASPD penalty immediately" do
      cavalier_id = catalog_id(:kn_cavaliermastery)
      riding_bit = Option.id(:riding)

      stub(SkillTree, :learn, fn progression, ^cavalier_id ->
        learned = Map.put(progression.learned_skills, cavalier_id, 1)
        {:ok, %{progression | learned_skills: learned, skill_point: progression.skill_point - 1}}
      end)

      :ok = StatusStorage.apply_status(:player, 1000, :sc_riding, val1: 0)

      state = swordman_state(1, %{cavalier_id => 0})
      state = put_in(state.game_state.option, riding_bit)

      assert {:noreply, new_state} = SkillLearningHandler.handle_learn_skill(cavalier_id, state)

      assert MountHandler.riding?(new_state)
      assert StatusStorage.get_status(:player, 1000, :sc_riding).val1 == 1
    end

    test "learning an unrelated skill while mounted leaves SC_RIDING untouched" do
      sword_id = catalog_id(:sm_sword)
      riding_bit = Option.id(:riding)

      :ok = StatusStorage.apply_status(:player, 1000, :sc_riding, val1: 5)

      state = swordman_state(1, %{1 => 9})
      state = put_in(state.game_state.option, riding_bit)

      assert {:noreply, _new_state} = SkillLearningHandler.handle_learn_skill(sword_id, state)

      assert StatusStorage.get_status(:player, 1000, :sc_riding).val1 == 5
    end

    test "learning KN_CAVALIERMASTERY while not mounted does not apply SC_RIDING" do
      cavalier_id = catalog_id(:kn_cavaliermastery)

      stub(SkillTree, :learn, fn progression, ^cavalier_id ->
        learned = Map.put(progression.learned_skills, cavalier_id, 1)
        {:ok, %{progression | learned_skills: learned, skill_point: progression.skill_point - 1}}
      end)

      state = swordman_state(1, %{cavalier_id => 0})

      assert {:noreply, new_state} = SkillLearningHandler.handle_learn_skill(cavalier_id, state)

      refute MountHandler.riding?(new_state)
      refute StatusStorage.has_status?(:player, 1000, :sc_riding)
    end
  end

  defp quest_definition(overrides \\ []) do
    struct!(
      %Definition{
        id: 9001,
        name: :test_quest_skill,
        display_name: "Test Quest Skill",
        max_level: 5,
        quest_skill: true,
        quest_owner_job: :novice
      },
      overrides
    )
  end

  defp stub_catalog_with_quest_definition do
    stub(Catalog, :by_id, fn
      9001 -> {:ok, quest_definition()}
      _other -> :error
    end)
  end

  test "restoring a saved training level updates the carry limit after Knowledge" do
    state = swordman_state(3, %{681 => 5})
    state = update_in(state.game_state.stats.modifiers, &Map.put(&1, :knowledge, 2))
    previous = Weight.max_weight(state.game_state.stats)
    limit = StatusParams.max_weight()
    expected = previous - 2 * 2000

    stub(CharacterPersistence, :update_character, fn _, _, _ -> {:ok, %{}} end)
    expect(StatusSync, :send_param, fn _, ^limit, ^expected -> :ok end)

    assert {{:ok, _}, updated} =
             ScriptEffectHandler.apply_op({:grant_skill, 681, 3, :permanent_grant}, state)

    assert updated.game_state.stats.progression.learned_skills == %{681 => 3}
    assert Weight.max_weight(updated.game_state.stats) == expected
    assert updated.game_state.stats.progression.skill_point == 3
  end

  describe "grant_skill/3" do
    test "grants a new skill, persists, and refreshes the SkillList without spending a point" do
      stub_catalog_with_quest_definition()
      state = swordman_state(3, %{})
      test_pid = self()

      expect(CharacterPersistence, :update_character, fn 1000, attrs, async: true ->
        send(test_pid, {:persisted, attrs})
        {:ok, %{}}
      end)

      assert {:ok, new_state} = SkillLearningHandler.grant_skill(9001, 2, state)

      progression = new_state.game_state.stats.progression
      assert progression.learned_skills[9001] == 2
      assert progression.skill_point == 3

      assert_received {:persisted, attrs}
      assert attrs == %{learned_skills: %{"9001" => 2}}

      assert_received {:send, :bulk, {:skill_list, %SkillList{}}}
      refute_received {:send, :gameplay, {:param_change, _}}
    end

    test "keeps the greater level on a repeated lower-level grant" do
      stub_catalog_with_quest_definition()

      stub(CharacterPersistence, :update_character, fn 1000, _attrs, async: true -> {:ok, %{}} end)

      state = swordman_state(3, %{9001 => 5})

      assert {:ok, new_state} = SkillLearningHandler.grant_skill(9001, 1, state)

      progression = new_state.game_state.stats.progression
      assert progression.learned_skills[9001] == 5
      assert progression.skill_point == 3
    end

    test "preserves unrelated learned skills" do
      stub_catalog_with_quest_definition()

      stub(CharacterPersistence, :update_character, fn 1000, _attrs, async: true -> {:ok, %{}} end)

      state = swordman_state(3, %{5 => 2})

      assert {:ok, new_state} = SkillLearningHandler.grant_skill(9001, 1, state)

      assert new_state.game_state.stats.progression.learned_skills == %{5 => 2, 9001 => 1}
    end

    test "returns an unknown_skill error and mutates nothing" do
      stub(Catalog, :by_id, fn 9999 -> :error end)
      reject(&CharacterPersistence.update_character/3)

      state = swordman_state(3, %{})

      assert SkillLearningHandler.grant_skill(9999, 1, state) == {:error, :unknown_skill}
      refute_received {:send, :bulk, {:skill_list, _}}
    end

    test "returns an invalid_level error and mutates nothing" do
      stub(Catalog, :by_id, fn 9001 -> {:ok, quest_definition()} end)
      reject(&CharacterPersistence.update_character/3)

      state = swordman_state(3, %{})

      assert SkillLearningHandler.grant_skill(9001, -1, state) == {:error, :invalid_level}
    end

    test "returns a not_grantable error for a non-quest definition and mutates nothing" do
      stub(Catalog, :by_id, fn 9001 ->
        {:ok, quest_definition(quest_skill: false, quest_owner_job: nil)}
      end)

      reject(&CharacterPersistence.update_character/3)

      state = swordman_state(3, %{})

      assert SkillLearningHandler.grant_skill(9001, 1, state) == {:error, :not_grantable}
    end
  end

  describe "give_all_skills/1" do
    test "maxes the current job tree and lineage quest skills without spending points or replacing other skills" do
      {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
      bash_id = catalog_id(:sm_bash)
      charge_id = catalog_id(:kn_chargeatk)
      fatal_blow_id = catalog_id(:sm_fatalblow)
      unrelated_id = catalog_id(:mg_firebolt)
      unrelated_quest_id = catalog_id(:mg_energycoat)
      state = player_state(knight_id, 4, %{bash_id => 1, unrelated_id => 1})

      stub(Calculator, :calculate_stats, fn stats, 1000 -> stats end)
      stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)
      stub(StatusSync, :send_params, fn _conn, _params -> :ok end)

      expect(CharacterPersistence, :update_character, fn 1000, attrs, async: true ->
        assert attrs.skill_point == 4

        assert attrs.learned_skills[Integer.to_string(bash_id)] ==
                 SkillTree.tree_for(knight_id)[bash_id].max_level

        assert attrs.learned_skills[Integer.to_string(charge_id)] ==
                 elem(Catalog.by_id(charge_id), 1).max_level

        {:ok, %{}}
      end)

      assert {:noreply, new_state} = ProgressionHandler.info({:give_all_skills}, state)
      progression = new_state.game_state.stats.progression
      assert progression.skill_point == 4

      assert progression.learned_skills[bash_id] ==
               SkillTree.tree_for(knight_id)[bash_id].max_level

      assert progression.learned_skills[charge_id] == elem(Catalog.by_id(charge_id), 1).max_level

      assert progression.learned_skills[fatal_blow_id] ==
               elem(Catalog.by_id(fatal_blow_id), 1).max_level

      assert progression.learned_skills[unrelated_id] == 1
      assert progression.learned_skills[unrelated_quest_id] == nil

      assert Enum.all?(SkillTree.tree_for(knight_id), fn {id, entry} ->
               if SkillTree.spirit_skill?(id),
                 do: not Map.has_key?(progression.learned_skills, id),
                 else: progression.learned_skills[id] >= entry.max_level
             end)

      assert_received {:send, :bulk, {:skill_list, %SkillList{skills: skills}}}

      assert Enum.any?(
               skills,
               &(&1.skill_id == charge_id and &1.level == progression.learned_skills[charge_id])
             )
    end

    test "teaches no spirit skill, keeping one already granted" do
      {:ok, alchemist_id} = AvailableJobs.job_name_to_id(:alchemist)
      granted_id = catalog_id(:am_twilight1)
      pharmacy_id = catalog_id(:am_pharmacy)
      state = player_state(alchemist_id, 0, %{granted_id => 1})

      stub(Calculator, :calculate_stats, fn stats, 1000 -> stats end)
      stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)
      stub(StatusSync, :send_params, fn _conn, _params -> :ok end)

      stub(CharacterPersistence, :update_character, fn 1000, _attrs, async: true -> {:ok, %{}} end)

      assert {:noreply, new_state} = ProgressionHandler.info({:give_all_skills}, state)
      learned = new_state.game_state.stats.progression.learned_skills

      assert learned[pharmacy_id] == 10
      assert learned[granted_id] == 1
      refute Map.has_key?(learned, catalog_id(:am_twilight2))
      refute Map.has_key?(learned, catalog_id(:am_twilight3))
    end
  end

  describe "packet dispatch" do
    test "a LearnSkill packet dispatches to the handler with the skill id" do
      sword_id = catalog_id(:sm_sword)
      state = %{game_state: %PlayerState{character_id: 1000}}

      expect(SkillLearningHandler, :handle_learn_skill, fn ^sword_id, st -> {:noreply, st} end)

      assert {:noreply, ^state} =
               PacketHandler.handle_message(%LearnSkill{skill_id: sword_id}, state)
    end
  end
end
