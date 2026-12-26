defmodule Aesir.ZoneServer.Unit.Player.LinkSkillsTest do
  @moduledoc """
  The skills a soul link lends its holder: never learned nor raisable, sent to
  the client when the link starts and ends, castable only while it is held, and
  settled again only by a full recalculation.
  """
  # Sync: the live session reads the shared database sandbox.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillList
  alias Aesir.Net.SkillMenuReply
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Landing
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.Handlers.CartHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillLearningHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(CharacterPersistence, :update_character, fn _id, _fields, _opts -> {:ok, %{}} end)
    :ok
  end

  @blacksmith 10
  @alchemist 18

  @basic 1
  @pushcart 39
  @change_cart 154
  @hammer_fall 110
  @adrenaline_rush 111
  @advanced_adrenaline_rush 459
  @pharmacy 228
  @twilight_1 496
  @twilight_2 497

  test "a held skill is not learned, not persisted and cannot be raised" do
    session = linked(:blacksmith, @blacksmith, %{@hammer_fall => 2, @adrenaline_rush => 5}, 1)
    player = session.game_state
    test = self()

    stub(CharacterPersistence, :update_character, fn _id, fields, _opts ->
      send(test, {:stored, fields})
      {:ok, %{}}
    end)

    assert PlayerCaster.skill_level(player, @advanced_adrenaline_rush) == 1
    refute Map.has_key?(learned(player), @advanced_adrenaline_rush)

    assert SkillLearningHandler.handle_learn_skill(@advanced_adrenaline_rush, session) ==
             {:noreply, session}

    {:noreply, _raised} = SkillLearningHandler.handle_learn_skill(@hammer_fall, session)
    assert_received {:stored, %{learned_skills: stored}}
    assert stored == %{"1" => 9, "110" => 3, "111" => 5}
  end

  test "a permanent grant of Twilight Alchemy 1 outlives the link" do
    session = linked(:alchemist, @alchemist, %{@pharmacy => 10})
    {:ok, granted} = SkillLearningHandler.grant_skill(@twilight_1, 1, session)

    ended = StatusManager.refresh_events(granted, end_link(granted))

    assert learned(ended.game_state)[@twilight_1] == 1
    assert PlayerCaster.skill_level(ended.game_state, @twilight_1) == 1
    assert PlayerCaster.skill_level(ended.game_state, @twilight_2) == 0
  end

  test "an active prerequisite raised while linked unlocks its skill at the next full recalculation" do
    session = linked(:blacksmith, @blacksmith, %{@hammer_fall => 2, @adrenaline_rush => 4}, 1)

    {:noreply, raised} = SkillLearningHandler.handle_learn_skill(@adrenaline_rush, session)
    player = raised.game_state
    assert learned(player)[@adrenaline_rush] == 5
    assert PlayerCaster.skill_level(player, @advanced_adrenaline_rush) == 0
    assert player.stats.generation == session.game_state.stats.generation

    assert PlayerCaster.skill_level(
             StatusManager.recalculate_stats(player),
             @advanced_adrenaline_rush
           ) == 0

    %{game_state: refreshed} = StatusManager.refresh_events(raised, [{:sc_spirit, :apply}])
    assert PlayerCaster.skill_level(refreshed, @advanced_adrenaline_rush) == 1
  end

  test "every cart change below Pushcart 10 unlocks what was raised while linked" do
    unmounted = raise_adrenaline_rush(merchant(5))
    {:noreply, mounted} = CartHandler.mount(merchant(5))
    mounted = raise_adrenaline_rush(mounted)

    for {name, session, change} <- [
          {:mount, unmounted, &CartHandler.mount/1},
          {:script_tier, mounted, &CartHandler.change_type(&1, 2)},
          {:chosen_tier, mounted, &choose_cart(&1, 2)},
          {:unmount, mounted, &CartHandler.unmount/1},
          {:chosen_remount, %{mounted | game_state: %{mounted.game_state | cart_type: 0}},
           &choose_cart(&1, 2)}
        ] do
      assert PlayerCaster.skill_level(session.game_state, @advanced_adrenaline_rush) == 0
      flush_skill_lists()

      {:noreply, changed} = change.(session)

      assert {name, PlayerCaster.skill_level(changed.game_state, @advanced_adrenaline_rush)} ==
               {name, 1}

      assert only_skill_list()[@advanced_adrenaline_rush] == {1, false}
    end
  end

  test "a cart change at Pushcart 10 unlocks nothing" do
    raised = raise_adrenaline_rush(merchant(10))
    {:noreply, mounted} = CartHandler.mount(raised)

    assert mounted.game_state.cart_type == 1
    assert PlayerCaster.skill_level(mounted.game_state, @advanced_adrenaline_rush) == 0
  end

  test "a cart change while a hit is still to land unlocks once it lands" do
    raised = raise_adrenaline_rush(merchant(5))
    landing = pending_landing(raised.game_state)

    {:noreply, mounted} = CartHandler.mount(raised)
    assert PlayerCaster.skill_level(mounted.game_state, @advanced_adrenaline_rush) == 0

    {:noreply, landed} = CombatActionHandler.land_hits(mounted, landing)
    assert PlayerCaster.skill_level(landed.game_state, @advanced_adrenaline_rush) == 1
  end

  test "a hold any status change left is a full recalculation once the hit lands" do
    raised = raise_adrenaline_rush(merchant(5))
    landing = pending_landing(raised.game_state)

    held = StatusManager.refresh_events(raised, [{:sc_increaseagi, :apply}])
    assert PlayerCaster.skill_level(held.game_state, @advanced_adrenaline_rush) == 0

    {:noreply, landed} = CombatActionHandler.land_hits(held, landing)
    assert landed.game_state.stats.generation > raised.game_state.stats.generation
    assert PlayerCaster.skill_level(landed.game_state, @advanced_adrenaline_rush) == 1
  end

  test "learning every skill at once unlocks behind an active prerequisite alone" do
    session = linked(:blacksmith, @blacksmith, %{})
    {:noreply, maxed} = SkillLearningHandler.give_all_skills(session)

    lowered =
      put_in(maxed.game_state.stats.progression.learned_skills[@adrenaline_rush], 4)
      |> StatusManager.refresh_events([{:sc_spirit, :apply}])

    assert PlayerCaster.skill_level(lowered.game_state, @advanced_adrenaline_rush) == 0

    {:noreply, again} = SkillLearningHandler.give_all_skills(lowered)
    refute Map.has_key?(learned(again.game_state), @advanced_adrenaline_rush)
    assert PlayerCaster.skill_level(again.game_state, @advanced_adrenaline_rush) == 1
  end

  test "a cast the link allowed still completes once the link has ended" do
    session = linked(:alchemist, @alchemist, %{@pharmacy => 10})
    {:ok, twilight} = Catalog.by_id(@twilight_1)
    assert PlayerCaster.knows?(session.game_state, twilight, 1, :begin) == :ok

    %{game_state: ended} = StatusManager.refresh_events(session, end_link(session))

    assert PlayerCaster.knows?(ended, twilight, 1, :completion) == :ok
    assert PlayerCaster.knows?(ended, twilight, 1, :begin) == {:error, :skill_not_learned}
  end

  test "a live session gets one skill list as its link starts and one as it ends" do
    row =
      Aesir.Factory.insert(:prontera_character,
        class: @blacksmith,
        base_level: 99,
        job_level: 50,
        hp: 1_000,
        sp: 500,
        job_change_levels: %{"second" => 1},
        learned_skills: %{"1" => 9, "110" => 2, "111" => 5}
      )

    session = start_supervised!({PlayerSession, %{character: row, connection_pid: self()}})
    :sys.replace_state(session, &put_in(&1.game_state.pending_map_load, nil))
    :sys.get_state(session)
    flush_skill_lists()

    :ok = start_link(:blacksmith, row.id)
    assert only_skill_list()[@advanced_adrenaline_rush] == {1, false}

    :ok = StatusInterpreter.remove_status(:player, row.id, :sc_spirit)
    refute Map.has_key?(only_skill_list(), @advanced_adrenaline_rush)

    %{game_state: ended} = PlayerSession.get_state(session)

    assert Interpreter.cast(ended, @advanced_adrenaline_rush, 1, :self) ==
             {:error, :skill_not_learned}
  end

  # A linked Blacksmith one point short of what unlocks its spirit skill.
  defp merchant(pushcart) do
    learned = %{
      @pushcart => pushcart,
      @change_cart => 1,
      @hammer_fall => 2,
      @adrenaline_rush => 4
    }

    linked(:blacksmith, @blacksmith, learned, 1)
  end

  defp raise_adrenaline_rush(session) do
    {:noreply, raised} = SkillLearningHandler.handle_learn_skill(@adrenaline_rush, session)
    assert learned(raised.game_state)[@adrenaline_rush] == 5
    raised
  end

  defp choose_cart(session, tier) do
    session
    |> SkillMenuHandler.open(@change_cart, :OPTIONS, [1, 2], 1, context: %{nonblocking: true})
    |> then(
      &SkillMenuHandler.handle_reply(
        %SkillMenuReply{src_skill_id: @change_cart, selected_id: tier},
        &1
      )
    )
  end

  # A landing whose target is not in the world: it only holds recalculations.
  defp pending_landing(player) do
    target = build(:mob_combatant, unit_id: 9_201)
    at = System.monotonic_time(:millisecond) + 60_000

    :ok =
      DelayedHit.track(%Landing{
        at: at,
        caster: {:player, player.character_id},
        impact:
          DelayedHit.capture(PlayerState.to_combatant(player), target.position, target, self()),
        land: fn caster, _target -> caster end
      })

    at
  end

  # A session whose player changed job at job level 1, so the nine Basic Skill
  # points reach the second job's tree, and then took the link.
  defp linked(link, job_id, learned, skill_point \\ 0) do
    player =
      build(:player_state,
        stats: %{
          progression: %{
            job_id: job_id,
            base_level: 99,
            job_level: 50,
            skill_point: skill_point,
            job_change_levels: %{"second" => 1},
            learned_skills: Map.put(learned, @basic, 9)
          }
        }
      )

    player = StatusManager.recalculate_stats(player)
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = start_link(link, player.character_id)

    StatusManager.refresh_events(build(:session_state, game_state: player), [{:sc_spirit, :apply}])
  end

  defp start_link(link, player_id) do
    StatusInterpreter.apply_status(:player, player_id, :sc_spirit,
      val1: 1,
      val2: SoulLink.skill_id(link),
      duration: 60_000,
      caster_id: player_id,
      source_type: :player
    )
  end

  defp end_link(session) do
    {:ok, events} =
      StatusInterpreter.remove_status_with_events(
        :player,
        session.game_state.character_id,
        :sc_spirit,
        owner_refresh: :defer
      )

    events
  end

  defp learned(player), do: player.stats.progression.learned_skills

  # The skills of the one list the session sends, as `{level, upgradable}`.
  defp only_skill_list do
    assert_receive {:send, _channel, {:skill_list, %SkillList{skills: skills}}}
    refute_receive {:send, _channel, {:skill_list, _another}}, 50
    Map.new(skills, &{&1.skill_id, {&1.level, &1.upgradable}})
  end

  defp flush_skill_lists do
    receive do
      {:send, _channel, {:skill_list, _list}} -> flush_skill_lists()
    after
      0 -> :ok
    end
  end
end
