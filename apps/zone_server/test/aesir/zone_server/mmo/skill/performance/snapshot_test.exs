defmodule Aesir.ZoneServer.Mmo.Skill.Performance.SnapshotTest do
  use ExUnit.Case, async: false
  use Mimic

  @moduletag :capture_log

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Snapshot, as: Song
  alias Aesir.ZoneServer.Mmo.Skills.Bard.BaAssassincross
  alias Aesir.ZoneServer.Mmo.Skills.Bard.BaWhistle
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.TestSupport.EnsembleSkill
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  @tag game_mode: :renewal
  test "an unpartied caster receives the finite song and remembers it" do
    caster = player(1, party_id: 0)
    assert Map.fetch!(caster, :last_song) == nil

    expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_whistle, params ->
      assert params[:val2] == 20
      assert params[:caster_id] == 1
      assert params[:duration] == 180_000
      assert params[:owner_refresh] == :notify
      :ok
    end)

    assert {:ok, result} =
             Song.snapshot(caster, BaWhistle.definition(), 1, :sc_whistle, [val2: 20], [])

    assert result.last_song == %{skill_id: 319, level: 1}
  end

  test "remembers an ensemble for Encore replay" do
    caster = player(1)

    assert Song.remember(caster, EnsembleSkill.definition().id, 1).last_song == %{
             skill_id: EnsembleSkill.definition().id,
             level: 1
           }
  end

  test "selects only living online same-map party members inside Chebyshev radius 15" do
    caster = player(1, party_id: 10)
    register(player(2, x: 115, y: 115))
    register(player(3, x: 116, y: 100))
    register(player(4, map: "geffen"))
    register(dead_player(5, x: 105))
    register(player(6, x: 105))

    stub(PartyManager, :get, fn 10 ->
      {:ok,
       %PartyState{
         party_id: 10,
         name: "Party",
         leader_char_id: 1,
         exp_share: false,
         item_pickup_share: false,
         members: %{
           1 => member(1),
           2 => member(2),
           3 => member(3),
           4 => member(4),
           5 => member(5),
           6 => %{member(6) | online: false}
         }
       }}
    end)

    test_pid = self()

    stub(StatusInterpreter, :apply_status, fn :player, target_id, :sc_whistle, _params ->
      send(test_pid, {:applied, target_id})
      :ok
    end)

    assert {:ok, _result} =
             Song.snapshot(caster, BaWhistle.definition(), 1, :sc_whistle, [val2: 20], [])

    assert_received {:applied, 1}
    assert_received {:applied, 2}
    refute_received {:applied, 3}
    refute_received {:applied, 4}
    refute_received {:applied, 5}
    refute_received {:applied, 6}
  end

  test "an ally song reaches the Homunculi of the caster's party in its area" do
    caster = player(1, party_id: 10)
    register(caster)
    register(player(2, party_id: 10, map: "geffen"))
    register(player(3, party_id: 11))
    stub(PartyManager, :get, fn 10 -> {:error, :not_found} end)

    for {owner, gid, x} <- [{2, 70, 110}, {2, 71, 116}, {3, 72, 110}] do
      homunculus =
        build(:homunculus_state,
          owner_character_id: owner,
          lifecycle: :active,
          hp: 50,
          max_hp: 100,
          world_gid: gid,
          map_name: "prontera",
          x: x,
          y: 100
        )

      :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
      :ok = SpatialIndex.add_unit(:homunculus, gid, x, 100, "prontera")
    end

    test_pid = self()

    stub(StatusInterpreter, :apply_status, fn type, id, :sc_whistle, _params ->
      send(test_pid, {:applied, type, id})
      :ok
    end)

    assert {:ok, _result} =
             Song.snapshot(caster, BaWhistle.definition(), 1, :sc_whistle, [val2: 20], radius: 15)

    assert_received {:applied, :player, 1}
    assert_received {:applied, :homunculus, 70}
    refute_received {:applied, _type, _id}
  end

  test "enemy scope applies only to hostile player and mob targets" do
    caster = player(1, party_id: 10)

    expect(Combat, :splash_targets, fn "prontera", {100, 100}, 4, 1 ->
      [{:player, 2}, {:mob, 3}]
    end)

    reject(&PartyManager.get/1)

    expect(StatusInterpreter, :apply_status, 2, fn unit_type,
                                                   target_id,
                                                   :sc_dontforgetme,
                                                   params ->
      assert {unit_type, target_id} in [{:player, 2}, {:mob, 3}]
      assert params[:caster_id] == 1
      assert params[:duration] == 60_000
      :ok
    end)

    assert {:ok, result} =
             Song.snapshot(
               caster,
               BaWhistle.definition(),
               1,
               :sc_dontforgetme,
               [val2: 31, val3: 7],
               scope: :enemy,
               radius: 4,
               duration: 60_000
             )

    assert result.last_song == %{skill_id: 319, level: 1}
  end

  test "applies eligibility per recipient and does not roll back independent failures" do
    caster = player(1, party_id: 10)
    register(player(2))
    register(player(3))

    stub(PartyManager, :get, fn 10 ->
      {:ok,
       %PartyState{
         party_id: 10,
         name: "Party",
         leader_char_id: 1,
         exp_share: false,
         item_pickup_share: false,
         members: %{1 => member(1), 2 => member(2), 3 => member(3)}
       }}
    end)

    test_pid = self()

    stub(StatusInterpreter, :apply_status, fn :player, target_id, :sc_assncross, _params ->
      send(test_pid, {:attempted, target_id})
      if target_id == 1, do: {:error, :target_gone}, else: :ok
    end)

    assert {:ok, result} =
             Song.snapshot(caster, BaAssassincross.definition(), 10, :sc_assncross, [val2: 20],
               eligible?: &(&1.character_id != 3)
             )

    assert_received {:attempted, 1}
    assert_received {:attempted, 2}
    refute_received {:attempted, 3}
    assert result.last_song == %{skill_id: 320, level: 10}
  end

  test "players scope includes the caster and nearby strangers but skips far and dead players" do
    caster = player(1)

    for p <- [caster, player(2, x: 103), player(3, x: 104), dead_player(4, x: 101)] do
      register(p)
      :ok = SpatialIndex.add_player(p.character_id, p.x, p.y, p.map_name)
    end

    test_pid = self()

    stub(StatusInterpreter, :apply_status, fn :player, id, :sc_whistle, _params ->
      send(test_pid, {:players_scope, id})
      :ok
    end)

    assert {:ok, _} =
             Song.snapshot(caster, BaWhistle.definition(), 1, :sc_whistle, [],
               scope: :players,
               radius: 3
             )

    assert_received {:players_scope, 1}
    assert_received {:players_scope, 2}
    refute_received {:players_scope, 3}
    refute_received {:players_scope, 4}
  end

  test "players scope includes the diagonal Chebyshev boundary" do
    caster = player(1)
    corner = player(2, x: 103, y: 103)
    register(corner)
    :ok = SpatialIndex.add_player(2, 103, 103, "prontera")
    expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_whistle, _ -> :ok end)
    expect(StatusInterpreter, :apply_status, fn :player, 2, :sc_whistle, _ -> :ok end)

    assert {:ok, _} =
             Song.snapshot(caster, BaWhistle.definition(), 1, :sc_whistle, [],
               scope: :players,
               radius: 3
             )
  end

  defp player(id, opts \\ []) do
    %Character{
      id: id,
      account_id: id,
      name: "Player#{id}",
      last_map: Keyword.get(opts, :map, "prontera"),
      last_x: Keyword.get(opts, :x, 100),
      last_y: Keyword.get(opts, :y, 100),
      class: 19,
      base_level: 100,
      job_level: 50,
      sex: "M",
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10,
      party_id: Keyword.get(opts, :party_id, 0)
    }
    |> PlayerState.new()
  end

  defp dead_player(id, opts) do
    state = player(id, opts)
    put_in(state.stats.current_state.hp, 0)
  end

  defp register(state) do
    UnitRegistry.register_unit(:player, state.character_id, PlayerState, state, self())
  end

  defp member(id), do: Member.new(id, "Player#{id}", 100, true, "prontera")

  @tag game_mode: :pre_renewal
  test "classic unpartied caster receives the classic one-minute song" do
    caster = player(1, party_id: 0)

    expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_whistle, params ->
      assert params[:duration] == 60_000
      :ok
    end)

    assert {:ok, result} =
             Song.snapshot(caster, BaWhistle.definition(), 1, :sc_whistle, [val2: 20], [])

    assert result.last_song == %{skill_id: 319, level: 1}
  end
end
