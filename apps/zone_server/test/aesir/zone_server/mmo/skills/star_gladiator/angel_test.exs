defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.AngelTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator, as: SG
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.NaturalHealHandler
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Timing
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> :ok end)
    :ok
  end

  test "9 resets every slot once after Earth Scroll and cancels Feeling" do
    state = session(4047)

    stub(CharacterPersistence, :update_character, fn id, changes ->
      assert StatusStorage.has_status?(:player, id, :sc_earthscroll)
      assert map_size(changes) == 6
      assert Enum.all?(changes, fn {_, value} -> is_nil(value) end)
      {:ok, :saved}
    end)

    {:noreply, armed} = NaturalHealHandler.handle_doridori(state)
    {:noreply, waiting} = NaturalHealHandler.handle_tick(armed, 499, &unexpected/0)
    {:noreply, cleared} = NaturalHealHandler.handle_tick(waiting, 1, fn -> 9 end)
    refute cleared.regen_timing.doridori
    refute cleared.pending_skill_menu
    assert cleared.game_state.star_gladiator == %SG{}
    assert_received {:send, _, {:star_gladiator_info, %{result: :RESET}}}
    NaturalHealHandler.handle_tick(cleared, 500, &unexpected/0)
    refute_received {:send, _, {:star_gladiator_info, _}}
  end

  test "10 misses and other lineages skip the draw" do
    for {job, roll} <- [{4047, fn -> 10 end}, {4046, &unexpected/0}] do
      state = session(job)
      {:noreply, armed} = NaturalHealHandler.handle_doridori(state)
      {:noreply, spent} = NaturalHealHandler.handle_tick(armed, 500, roll)
      refute spent.regen_timing.doridori
      assert state.game_state.star_gladiator == spent.game_state.star_gladiator
      refute_received {:send, _, {:star_gladiator_info, _}}
    end
  end

  test "failed_reset_keeps_all_six" do
    stub(CharacterPersistence, :update_character, fn _, _ -> {:error, :unavailable} end)
    {:noreply, armed} = NaturalHealHandler.handle_doridori(session(4047))
    {:noreply, spent} = NaturalHealHandler.handle_tick(armed, 500, fn -> 9 end)
    assert armed.game_state.star_gladiator == spent.game_state.star_gladiator
    assert armed.pending_skill_menu == spent.pending_skill_menu
    refute spent.regen_timing.doridori
    refute_received {:send, _, {:star_gladiator_info, _}}
  end

  defp unexpected, do: flunk("unexpected Angel draw")

  defp session(job) do
    player =
      build(:player_state,
        action_state: :sitting,
        taekwon_rest: true,
        star_gladiator: %SG{
          feel_sun: "a",
          feel_moon: "b",
          feel_star: "c",
          hate_sun: 0,
          hate_moon: 1,
          hate_star: 2
        },
        stats: %{
          current_state: %{hp: 100, sp: 10},
          combat_stats: %CombatStats{},
          progression: %{job_id: job, learned_skills: %{423 => 5}}
        }
      )

    :ok = UnitRegistry.register_player(player, self())

    build(:session_state,
      game_state: player,
      connection_pid: self(),
      pending_skill_menu: %{skill_id: 427},
      regen_timing: %Timing{skill_sp_acc: 9500, hp_last_ms: 0, sp_last_ms: 0}
    )
  end
end
