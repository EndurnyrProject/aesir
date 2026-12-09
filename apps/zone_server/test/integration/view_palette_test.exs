defmodule Aesir.ZoneServer.Integration.ViewPaletteTest do
  @moduledoc """
  The view clothes palette across session boundaries: a hidden view never
  reaches the persisted colour, a relog loads the view from it, a warp sends
  the owner the palette it draws, and a look-redrawing status's end shows the
  saved colour again. A real Mirror Image cast hides the palette and its
  expiry shows it again.

  The replays queue real messages on a suspended session, in the order of a
  schedule, and read the owner's clothes palettes in delivery order.
  """

  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SpriteChange
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Cicada
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @moduletag :capture_log

  @mirror_image 532

  test "view_palette_relog: a relog loads the view from the unchanged persisted colour" do
    character = Aesir.Factory.insert(:character, clothes_color: 3)
    session = start_player_session(character: character)

    hide_view(session.pid)
    end_player_session(session)

    reloaded = Repo.get!(Character, character.id)
    assert reloaded.clothes_color == 3

    relogged = start_player_session(character: reloaded)
    on_exit(fn -> end_player_session(relogged) end)

    assert get_player_state(relogged.pid).view_clothes_color == 3
  end

  test "view_palette_warp_resend: after a warp the owner receives its hidden palette" do
    start_per_test_map("ein_dun01")
    character = Aesir.Factory.insert(:character, clothes_color: 3)
    session = start_player_session(character: character)
    on_exit(fn -> end_player_session(session) end)

    hide_view(session.pid)
    flush_packets()

    PlayerSession.warp(session.pid, "ein_dun01", 261, 262)
    assert_eventually(fn -> get_player_state(session.pid).map_name == "ein_dun01" end)
    simulate_incoming_message(session.pid, %MapLoaded{})

    gid = character.id
    sprites = collect_packets_of_type(SpriteChange, 500)
    assert Enum.any?(sprites, &match?(%SpriteChange{gid: ^gid, type: 7, val: 0}, &1))
  end

  test "view_palette_send_look: Summer ending shows the saved colour over a hidden view" do
    character = Aesir.Factory.insert(:character, clothes_color: 3)
    session = start_player_session(character: character)
    on_exit(fn -> end_player_session(session) end)

    hide_view(session.pid)

    :ok = Interpreter.apply_status(:player, character.id, :sc_summer, duration: 60_000)
    flush_packets()
    :ok = Interpreter.remove_status(:player, character.id, :sc_summer)

    assert_eventually(fn -> get_player_state(session.pid).view_clothes_color == 3 end)
    gid = character.id
    sprites = collect_packets_of_type(SpriteChange, 200)
    assert Enum.any?(sprites, &match?(%SpriteChange{gid: ^gid, type: 7, val: 3}, &1))
  end

  test "view_palette_mirror_image: the cast draws 0 and its expiry draws 3, in that order" do
    character =
      Aesir.Factory.insert(:character,
        class: 25,
        base_level: 99,
        int: 99,
        clothes_color: 3,
        sp: 1_000,
        max_sp: 1_000,
        learned_skills: %{"532" => 1}
      )

    Aesir.Factory.insert(:inventory_item, character: character, nameid: 7524, amount: 1)
    session = start_player_session(character: character)
    on_exit(fn -> end_player_session(session) end)
    id = character.id

    :ok = Interpreter.apply_status(:player, id, :sc_nen, val1: 1, duration: 60_000)
    flush_packets()

    simulate_incoming_message(session.pid, %SkillCast{skill_id: 532, level: 1, target_id: id})

    assert_eventually(fn ->
      StatusStorage.has_status?(:player, id, :sc_bunsinjyutsu) and
        get_player_state(session.pid).view_clothes_color == 0
    end)

    StatusStorage.update_status(:player, id, :sc_bunsinjyutsu, fn entry ->
      %{entry | expires_at: System.monotonic_time(:millisecond) - 1}
    end)

    StatusTickManager.force_tick()

    assert_eventually(fn -> get_player_state(session.pid).view_clothes_color == 3 end)

    palettes =
      for %SpriteChange{gid: ^id, type: 7, val: val} <- collect_packets_of_type(SpriteChange, 100),
          do: val

    assert palettes == [0, 3]
  end

  describe "replay" do
    test "an expiry, then a queued setlook 0 and a recast, before the expiry's notice: [3, 0]" do
      {pid, id} = ninja()
      cast_mirror_image(pid, id, 10)
      %StatusEntry{generation: first} = StatusStorage.get_status(:player, id, :sc_bunsinjyutsu)
      flush_packets()

      # The recast waits out the first cast's after-cast delay.
      assert_eventually(fn ->
        PlayerState.act_ready?(get_player_state(pid), System.monotonic_time(:millisecond))
      end)

      start_cast(pid, id, 5)
      :ok = :sys.suspend(pid)
      assert :sys.get_state(pid).game_state.casting != nil

      setlook = Task.async(fn -> PlayerSession.script_apply(pid, {:set_look, 7, 0}) end)
      await_queued(pid, :setlook)
      await_queued(pid, :cast_complete)
      expire(id)
      await_queued(pid, :notice)
      assert queued(pid) == [:setlook, :cast_complete, :notice]

      :ok = :sys.resume(pid)
      Task.await(setlook)

      assert_eventually(fn -> recast?(id, first) end)
      gs = get_player_state(pid)
      assert {gs.clothes_color, gs.view_clothes_color, gs.dye} == {0, 0, nil}
      assert palettes(id) == [3, 0]
    end

    test "a cast, then a queued setlook 0, then the end: [0, 0, 3]" do
      {pid, id} = ninja()
      flush_packets()

      start_cast(pid, id, 5)
      :ok = :sys.suspend(pid)
      await_queued(pid, :cast_complete)
      setlook = Task.async(fn -> PlayerSession.script_apply(pid, {:set_look, 7, 0}) end)
      await_queued(pid, :setlook)
      assert queued(pid) == [:cast_complete, :setlook]

      :ok = :sys.resume(pid)
      Task.await(setlook)
      expire(id)

      assert_eventually(fn -> get_player_state(pid).view_clothes_color == 3 end)
      assert get_player_state(pid).clothes_color == 0
      assert palettes(id) == [0, 0, 3]
    end

    test "an expiry, then a job change, then a queued setlook 0: [3, 3, 0]" do
      {:ok, knight} = AvailableJobs.job_name_to_id(:knight)
      {pid, id} = ninja()
      cast_mirror_image(pid, id, 10)
      flush_packets()

      :ok = :sys.suspend(pid)
      expire(id)
      await_queued(pid, :notice)
      send(pid, {:progression, {:change_job, knight}})
      setlook = Task.async(fn -> PlayerSession.script_apply(pid, {:set_look, 7, 0}) end)
      await_queued(pid, :setlook)
      assert queued(pid) == [:notice, :job, :setlook]

      :ok = :sys.resume(pid)
      Task.await(setlook)

      assert get_player_state(pid).view_clothes_color == 0
      assert palettes(id) == [3, 3, 0]
    end

    test "a warp ack after the expiry and before its notice draws the restored colour" do
      start_per_test_map("ein_dun01")
      {pid, id} = ninja()
      cast_mirror_image(pid, id, 10)
      PlayerSession.warp(pid, "ein_dun01", 261, 262)
      assert_eventually(fn -> get_player_state(pid).map_name == "ein_dun01" end)
      flush_packets()

      :ok = :sys.suspend(pid)
      simulate_incoming_message(pid, %MapLoaded{})
      expire(id)
      await_queued(pid, :notice)
      assert queued(pid) == [:ack, :notice]

      :ok = :sys.resume(pid)

      assert get_player_state(pid).view_clothes_color == 3
      assert palettes(id) == [3]
    end
  end

  describe "an end outside the expiry restores the hidden colour" do
    test "death" do
      {pid, id} = ninja()
      flush_packets()
      cast_mirror_image(pid, id, 10)

      PlayerSession.apply_damage(pid, 1_000_000)

      assert_restored(pid, id)
    end

    test "a Dispel from another process" do
      {pid, id} = ninja()
      flush_packets()
      cast_mirror_image(pid, id, 10)

      Task.await(Task.async(fn -> :ok = Dispel.dispel({:player, id}) end))

      assert_restored(pid, id)
    end

    test "the last Cicada charge" do
      {pid, id} = ninja()
      flush_packets()
      cast_mirror_image(pid, id, 10)
      %StatusEntry{val2: charges} = StatusStorage.get_status(:player, id, :sc_bunsinjyutsu)
      hit = %{dmg_type: :physical}

      for _charge <- 1..charges do
        {:evaded, reservation} = Cicada.evade(:player, id, hit)
        :ok = Cicada.block(:player, id, reservation, hit, nil)
      end

      assert_restored(pid, id)
    end
  end

  defp ninja do
    character =
      Aesir.Factory.insert(:character,
        class: 25,
        base_level: 99,
        int: 99,
        clothes_color: 3,
        sp: 1_000,
        max_sp: 1_000,
        learned_skills: %{"532" => 10}
      )

    Aesir.Factory.insert(:inventory_item, character: character, nameid: 7524, amount: 10)

    session = start_player_session(character: character)
    on_exit(fn -> end_player_session(session) end)
    {session.pid, character.id}
  end

  defp start_cast(pid, id, level) do
    :ok = Interpreter.apply_status(:player, id, :sc_nen, val1: 1, duration: 60_000)

    simulate_incoming_message(pid, %SkillCast{
      skill_id: @mirror_image,
      level: level,
      target_id: id
    })
  end

  defp cast_mirror_image(pid, id, level) do
    start_cast(pid, id, level)

    assert_eventually(fn ->
      StatusStorage.has_status?(:player, id, :sc_bunsinjyutsu) and
        get_player_state(pid).view_clothes_color == 0
    end)
  end

  defp recast?(id, first) do
    match?(
      %StatusEntry{generation: generation} when generation != first,
      StatusStorage.get_status(:player, id, :sc_bunsinjyutsu)
    )
  end

  defp expire(id) do
    StatusStorage.update_status(:player, id, :sc_bunsinjyutsu, fn entry ->
      %{entry | expires_at: System.monotonic_time(:millisecond) - 1}
    end)

    StatusTickManager.force_tick()
  end

  defp assert_restored(pid, id) do
    assert_eventually(fn ->
      not StatusStorage.has_status?(:player, id, :sc_bunsinjyutsu) and
        get_player_state(pid).view_clothes_color == 3
    end)

    assert palettes(id) == [0, 3]
  end

  defp palettes(id) do
    for %SpriteChange{gid: ^id, type: 7, val: val} <- collect_packets_of_type(SpriteChange, 200),
        do: val
  end

  defp await_queued(pid, kind), do: assert_eventually(fn -> kind in queued(pid) end)

  defp queued(pid) do
    {:messages, messages} = Process.info(pid, :messages)
    messages |> Enum.map(&queued_kind/1) |> Enum.reject(&is_nil/1)
  end

  defp queued_kind({:"$gen_call", _from, {:npc, {:script_apply, {:set_look, 7, _color}}}}),
    do: :setlook

  defp queued_kind({:skill, {:cast_complete, _token}}), do: :cast_complete
  defp queued_kind({:stats, {:status_changed, :sc_bunsinjyutsu, :removed}}), do: :notice
  defp queued_kind({:progression, {:change_job, _job_id}}), do: :job
  defp queued_kind({:message, %MapLoaded{}}), do: :ack
  defp queued_kind(_message), do: nil

  # Sets the session's view directly, without a status.
  defp hide_view(pid) do
    :sys.replace_state(pid, fn state -> put_in(state.game_state.view_clothes_color, 0) end)
    assert get_player_state(pid).view_clothes_color == 0
  end
end
