defmodule Aesir.ZoneServer.Integration.SkillEffectCastersIntegrationTest do
  @moduledoc """
  A no-damage skill shows its effect to players in range whoever casts it: a
  monster's support cast and a homunculus's status skill reach a watching
  player, and a player's refused buff reaches the client with a failed result.
  """
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Commons.Models.Homunculus
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillEffect
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Inventory.Persistence, as: InventoryPersistence
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @map "prontera"
  @assumptio 361
  @urgent_escape 8_002
  @aspersio 68
  @holy_water 523

  test "a player sees a monster's support cast" do
    _observer = observer_session(:watcher, {153, 150})
    mob = spawn_mob({150, 150})
    flush_observer(:watcher)
    row = %{skill: "HP_ASSUMPTIO", skill_id: @assumptio, target: :self, level: 5}

    test_pid = self()

    :sys.replace_state(mob.pid, fn state ->
      result = Executor.execute(state, row)
      send(test_pid, {:cast, result})

      case result do
        {:ok, %MobState{} = cast_state} -> cast_state
        _refused -> state
      end
    end)

    assert_receive {:cast, {:ok, %MobState{}}}

    assert [%SkillEffect{src_id: src_id, target_id: target_id, level: 5, result: 1}] =
             observer_effects(:watcher, @assumptio)

    assert {src_id, target_id} == {mob.unit_id, mob.unit_id}
  end

  test "a player sees a homunculus's status skill" do
    owner = start_lif(%{"#{@urgent_escape}" => 1})
    _observer = observer_session(:watcher, {153, 150})
    gid = PlayerSession.get_state(owner.pid).homunculus.world_gid
    flush_observer(:watcher)

    assert {:ok, _state} = homunculus_cast(owner.pid, @urgent_escape, 1)

    assert [%SkillEffect{src_id: ^gid, target_id: ^gid, result: 1}] =
             observer_effects(:watcher, @urgent_escape)
  end

  test "a refused buff reaches the client with result 0" do
    priest = priest_session()
    mob = spawn_mob({152, 150})
    flush_packets()

    simulate_incoming_message(priest.pid, %SkillCast{
      skill_id: @aspersio,
      level: 1,
      target_id: mob.unit_id
    })

    assert_receive {:packet_sent, %SkillEffect{skill_id: @aspersio} = effect, _}, 3_000

    assert {effect.src_id, effect.target_id, effect.result} ==
             {priest.character.id, mob.unit_id, 0}
  end

  defp spawn_mob(position) do
    mob = start_mob_session(map_name: @map, position: position)
    on_exit(fn -> if Process.alive?(mob.pid), do: end_mob_session(mob) end)
    mob
  end

  defp observer_session(label, position) do
    character =
      insert(:character, last_map: @map, last_x: elem(position, 0), last_y: elem(position, 1))

    test_pid = self()
    connection = spawn_link(fn -> connection_loop(test_pid, label) end)

    session =
      start_player_session(
        character: character,
        connection_pid: connection,
        map_name: @map,
        position: position
      )

    on_exit(fn -> if Process.alive?(session.pid), do: end_player_session(session) end)
    session
  end

  defp connection_loop(test_pid, label) do
    receive do
      :stop ->
        :ok

      {:send, _channel, {_tag, proto}} ->
        send(test_pid, {:observer_packet, label, proto})
        connection_loop(test_pid, label)

      _other ->
        connection_loop(test_pid, label)
    end
  end

  defp flush_observer(label) do
    receive do
      {:observer_packet, ^label, _packet} -> flush_observer(label)
    after
      100 -> :ok
    end
  end

  defp observer_effects(label, skill_id, acc \\ []) do
    receive do
      {:observer_packet, ^label, %SkillEffect{skill_id: ^skill_id} = effect} ->
        observer_effects(label, skill_id, [effect | acc])
    after
      300 -> Enum.reverse(acc)
    end
  end

  defp start_lif(learned_skills) do
    character =
      insert(:character, class: 18, base_level: 50, job_level: 50, last_map: @map)

    {:ok, _row} =
      %Homunculus{}
      |> Homunculus.changeset(%{
        character_id: character.id,
        class_id: 6_001,
        name: "Lif",
        lifecycle: "active",
        level: 20,
        hp: 100,
        max_hp: 500,
        sp: 300,
        max_sp: 300,
        active_remaining_ms: 1_800_000,
        learned_skills: learned_skills
      })
      |> Repo.insert()

    session =
      start_player_session(
        character: Repo.preload(character, :homunculus),
        map_name: @map,
        position: {150, 150}
      )

    on_exit(fn -> if Process.alive?(session.pid), do: end_player_session(session) end)
    assert eventually(fn -> PlayerSession.get_state(session.pid).homunculus.world_gid end)
    session
  end

  defp homunculus_cast(pid, skill_id, level) do
    caller = self()

    :sys.replace_state(pid, fn state ->
      result = CastingHandler.begin(state, skill_id, level, :self)
      send(caller, {:homunculus_cast, result})

      case result do
        {:ok, updated} -> updated
        {:error, _reason, original} -> original
        {:stop, _reason, stopped} -> stopped
      end
    end)

    assert_receive {:homunculus_cast, result}
    result
  end

  defp priest_session do
    character =
      insert(:character,
        class: 8,
        base_level: 50,
        job_level: 40,
        sp: 500,
        max_sp: 500,
        last_map: @map,
        learned_skills: %{"#{@aspersio}" => 1}
      )

    {:ok, _item} =
      InventoryPersistence.insert_item(character.id, %{
        nameid: @holy_water,
        amount: 1,
        identify: 1
      })

    session = start_player_session(character: character, map_name: @map, position: {150, 150})
    on_exit(fn -> if Process.alive?(session.pid), do: end_player_session(session) end)
    session
  end
end
