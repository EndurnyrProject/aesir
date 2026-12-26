defmodule Aesir.ZoneServer.Unit.Player.TaekwonRankerSkillTreeTest do
  @moduledoc """
  The TaeKwon ranker's skill tree: which skills it holds and at what level, the
  Basic Skill and quest exceptions, the spent-points gate, and how a held skill
  reads for casting, passives and the skill list, cannot be raised, and stops a
  skill reset.
  """
  # Sync: the TaeKwon board is a named process with a named table that reads
  # the database from its own process through the shared sandbox.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillList
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @taekwon 4046
  @baby_taekwon 4225
  @basic 1
  @first_aid 142
  @running 411
  @tornado_stance 412
  @happy_break 423
  @mission 493

  describe "the ranker tree" do
    test "holds every TaeKwon tree skill at its cap and keeps the learned levels" do
      progression = progression(%{@basic => 9, @running => 3})

      {kept, overlay} = SkillTree.ranker_tree(progression, true)

      assert kept == progression
      assert %{@running => 10, @tornado_stance => 1, @happy_break => 10, @mission => 1} = overlay
      assert Map.keys(overlay) |> Enum.sort() == tree_skills(@taekwon) -- [@basic, @first_aid]
    end

    test "raises Basic Skill to its cap as a learned level, not a held one" do
      {kept, overlay} = SkillTree.ranker_tree(progression(%{@basic => 2, @running => 7}), true)

      assert kept.learned_skills == %{@basic => 9, @running => 7}
      refute Map.has_key?(overlay, @basic)
    end

    test "gives nothing with an unspent point, without eligibility, or below a Novice's 9 points" do
      for {progression, eligible?} <- [
            {progression(%{@basic => 9}, skill_point: 1), true},
            {progression(%{@basic => 9}), false},
            {progression(%{@basic => 8, @first_aid => 1}), true}
          ] do
        assert SkillTree.ranker_tree(progression, eligible?) == {progression, %{}}
      end
    end

    @tag game_mode: :renewal
    test "a Baby TaeKwon below a Novice's points reaches only the Baby Novice tree" do
      progression = progression(%{@basic => 3}, job_id: @baby_taekwon)

      {kept, overlay} = SkillTree.ranker_tree(progression, true)

      assert kept.learned_skills == %{@basic => 9}
      refute Map.has_key?(overlay, @running)
    end
  end

  describe "a ranker's session" do
    setup do
      stub(CharacterPersistence, :update_character, fn _id, _fields, _opts -> :ok end)
      :ok
    end

    test "casting, passives and the skill list read the held level" do
      player = ranker(%{@basic => 9, @running => 3})

      assert PlayerCaster.skill_level(player, @running) == 10
      assert PlayerCaster.knows?(player, definition(@tornado_stance), 1, :begin) == :ok
      assert Stats.effective_skills(player.stats)[@happy_break] == 10

      %SkillList{skills: skills} = SkillListView.build(player)
      running = Enum.find(skills, &(&1.skill_id == @running))
      assert {running.level, running.upgradable} == {10, false}
    end

    test "a held skill cannot be raised, even with a point to spend" do
      player = ranker(%{@basic => 9, @running => 3})
      player = put_in(player.stats.progression.skill_point, 1)
      session = build(:session_state, game_state: player)

      assert SkillLearningHandler.handle_learn_skill(@running, session) == {:noreply, session}
    end

    test "spending the last point applies the tree at once, storing only learned levels" do
      row = taekwon_row()
      start_supervised!(TaekwonBoard)
      player = player(row, %{@basic => 9, @running => 3}, skill_point: 1)
      :ok = UnitRegistry.register_unit(:player, row.id, PlayerState, player, self())
      test = self()

      stub(CharacterPersistence, :update_character, fn _id, fields, _opts ->
        send(test, {:stored, fields})
        :ok
      end)

      {:noreply, learned} =
        SkillLearningHandler.handle_learn_skill(
          @running,
          build(:session_state, game_state: player)
        )

      progression = learned.game_state.stats.progression
      assert {progression.skill_point, progression.learned_skills[@running]} == {0, 4}
      assert learned.game_state.stats.ranker_skills[@running] == 10
      assert_received {:stored, %{learned_skills: %{"1" => 9, "411" => 4}, skill_point: 0}}
    end

    test "raising an active skill never recalculates: the last point settles the tree alone" do
      row = taekwon_row()
      player = player(row, %{@basic => 9, @running => 3}, skill_point: 2)
      player = put_in(player.stats.granted_skills, %{28 => 1})
      :ok = UnitRegistry.register_unit(:player, row.id, PlayerState, player, self())
      start_supervised!(TaekwonBoard)
      session = build(:session_state, game_state: player)
      max_hp = player.stats.derived_stats.max_hp
      assert Calculator.calculate_stats(player.stats, row.id).derived_stats.max_hp > max_hp

      {:noreply, raised} = SkillLearningHandler.handle_learn_skill(@running, session)
      assert raised.game_state.stats.derived_stats.max_hp == max_hp
      assert Stats.temporary_skills(raised.game_state.stats) == %{28 => 1}

      {:noreply, last} = SkillLearningHandler.handle_learn_skill(@running, raised)
      assert last.game_state.stats.derived_stats.max_hp == max_hp
      assert PlayerCaster.skill_level(last.game_state, @happy_break) == 10
      refute Map.has_key?(Stats.temporary_skills(last.game_state.stats), 28)
    end

    test "a ranker's skill reset changes nothing; anyone else's refunds all but Basic Skill" do
      ranked = ranker(%{@basic => 9, @running => 3})
      session = build(:session_state, game_state: ranked)
      assert ProgressionHandler.reset_skills(session) == {:ok, session}

      below = taekwon_row(base_level: 89)
      player = player(below, %{@basic => 9, @running => 3})
      :ok = UnitRegistry.register_unit(:player, below.id, PlayerState, player, self())

      {:ok, reset} = ProgressionHandler.reset_skills(build(:session_state, game_state: player))
      progression = reset.game_state.stats.progression
      assert {progression.learned_skills, progression.skill_point} == {%{@basic => 9}, 3}
    end
  end

  defp progression(learned, attrs \\ []) do
    struct!(
      PlayerProgression,
      Keyword.merge(
        [
          job_id: @taekwon,
          base_level: 90,
          job_level: 50,
          skill_point: 0,
          learned_skills: learned
        ],
        attrs
      )
    )
  end

  defp tree_skills(job_id), do: job_id |> SkillTree.tree_for() |> Map.keys() |> Enum.sort()

  defp definition(skill_id) do
    {:ok, definition} = Aesir.ZoneServer.Mmo.Skill.Catalog.by_id(skill_id)
    definition
  end

  defp taekwon_row(attrs \\ []) do
    Aesir.Factory.insert(
      :character,
      Keyword.merge([class: @taekwon, base_level: 90, fame: 5], attrs)
    )
  end

  # A ranked TaeKwon whose stats come from a full recalculation on the board.
  defp ranker(learned) do
    row = taekwon_row()
    start_supervised!(TaekwonBoard)
    player = player(row, learned)
    :ok = UnitRegistry.register_unit(:player, row.id, PlayerState, player, self())
    player
  end

  defp player(row, learned, attrs \\ []) do
    player =
      build(:player_state,
        character_id: row.id,
        stats: %{
          progression:
            Map.from_struct(
              progression(learned, Keyword.merge([base_level: row.base_level], attrs))
            )
        }
      )

    %{player | stats: Calculator.calculate_stats(player.stats, row.id)}
  end
end
