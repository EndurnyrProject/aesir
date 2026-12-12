defmodule Aesir.ZoneServer.Unit.Player.Handlers.DyeHandlerTest do
  @moduledoc """
  Mirror Image's dye in the owner's turn: a start over a non-zero view saves
  the colour and draws 0, an end draws the saved colour only while the view is
  still 0, a job change writes the view without touching the saved colour, a
  refresh drops the saved colour without an end, and a look-redrawing status's
  end draws the saved colour. Mailbox orderings are replayed in
  `test/integration/view_palette_test.exs`.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.Factory, only: [build: 2]

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SpriteChange
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.DyeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
  @knight_id knight_id

  setup :set_mimic_from_context

  setup do
    test_pid = self()
    char_id = System.unique_integer([:positive])

    state = session(char_id, 3)
    info = PlayerState.get_entity_info(state.game_state)

    stub(UnitRegistry, :update_unit_state, fn :player, ^char_id, _game_state -> :ok end)
    stub(UnitRegistry, :get_unit_info, fn :player, ^char_id -> {:ok, info} end)

    stub(Broadcast, :to_visible_players, fn _game_state, packet, opts ->
      send(test_pid, {:visible, packet, opts})
      :ok
    end)

    stub(CharacterPersistence, :update_character, fn ^char_id, _attrs, _opts ->
      {:ok, %Character{}}
    end)

    on_exit(fn -> StatusStorage.remove_status(:player, char_id, :sc_bunsinjyutsu) end)

    %{char_id: char_id, state: state}
  end

  test "colour 3: the start draws 0 for everyone, the end draws 3", %{char_id: id, state: state} do
    started = start(state)

    assert started.game_state.view_clothes_color == 0
    assert owner_palettes() == [0]
    assert_received {:visible, %SpriteChange{gid: ^id, type: 7, val: 0}, exclude_id: ^id}

    ended = expire_and_notify(started)

    assert {ended.game_state.view_clothes_color, ended.game_state.dye} == {3, nil}
    assert owner_palettes() == [3]
    assert_received {:visible, %SpriteChange{gid: ^id, type: 7, val: 3}, exclude_id: ^id}
  end

  test "colour 0: neither the start nor the end draws", %{char_id: id} do
    state = id |> session(0) |> start() |> expire_and_notify()

    assert {state.game_state.view_clothes_color, state.game_state.dye} == {0, nil}
    assert owner_palettes() == []
    refute_received {:visible, _packet, _opts}
  end

  test "a job change shows the saved colour and the end then draws nothing",
       %{char_id: id, state: state} do
    started = start(state)
    {:ok, changed} = ProgressionHandler.apply_job_change(@knight_id, started)

    assert changed.game_state.view_clothes_color == 3
    assert owner_palettes() == [0, 3]
    assert_received {:visible, %SpriteChange{gid: ^id, type: 7, val: 3}, exclude_id: ^id}

    ended = expire_and_notify(changed)

    assert owner_palettes() == []
    assert {ended.game_state.view_clothes_color, ended.game_state.dye} == {3, nil}
  end

  test "a refresh at view 0 loses the saved colour on both ends", %{char_id: id, state: state} do
    started = start(state)
    refreshed = start(started)

    assert refreshed.game_state.dye == nil

    {{:ok, _game_state}, relooked} =
      ScriptEffectHandler.apply_op({:set_look, 1, started.game_state.hair}, refreshed)

    ended = expire_and_notify(relooked)

    assert owner_palettes() == [0]
    assert ended.game_state.view_clothes_color == 0
    refute StatusStorage.has_status?(:player, id, :sc_bunsinjyutsu)
  end

  test "an owner-side removal with no notice restores on reconcile", %{char_id: id, state: state} do
    started = start(state)
    StatusStorage.remove_status(:player, id, :sc_bunsinjyutsu)
    reconciled = DyeHandler.reconcile(started)

    assert owner_palettes() == [0, 3]
    assert {reconciled.game_state.view_clothes_color, reconciled.game_state.dye} == {3, nil}
    assert DyeHandler.reconcile(reconciled) == reconciled
  end

  test "a skill reset that ends Mirror Image restores the colour in the same turn",
       %{char_id: id, state: state} do
    progression = %{state.game_state.stats.progression | learned_skills: %{532 => 1}}
    stats = %{state.game_state.stats | progression: progression}
    started = start(%{state | game_state: %{state.game_state | stats: stats}})

    {:ok, reset} = ProgressionHandler.reset_skills(started)

    refute StatusStorage.has_status?(:player, id, :sc_bunsinjyutsu)
    assert owner_palettes() == [0, 3]
    assert {reset.game_state.view_clothes_color, reset.game_state.dye} == {3, nil}
  end

  test "a look-redrawing status's end draws the saved colour over a hidden view",
       %{char_id: id, state: state} do
    hidden = put_in(state.game_state.view_clothes_color, 0)
    redrawn = DyeHandler.settle_events(hidden, [{:sc_summer, :removed}, {:sc_summer, :apply}])

    assert owner_palettes() == [3]
    assert_received {:visible, %SpriteChange{gid: ^id, type: 7, val: 3}, exclude_id: ^id}
    assert redrawn.game_state.view_clothes_color == 3
  end

  test "a look-redrawing status's end under Mirror Image leaves its end nothing to draw",
       %{state: state} do
    started = start(state)
    redrawn = DyeHandler.settle_events(started, [{:sc_summer, :removed}])
    ended = expire_and_notify(redrawn)

    assert owner_palettes() == [0, 3]
    assert {ended.game_state.view_clothes_color, ended.game_state.dye} == {3, nil}
  end

  test "a look-redrawing status's start shows the base, hides both hands and shows the view",
       %{char_id: id, state: state} do
    on_exit(fn -> StatusStorage.remove_status(:player, id, :sc_summer) end)
    armed = arm(state)
    job = armed.game_state.stats.progression.job_id

    {:ok, events} =
      Interpreter.apply_status_with_events(:player, id, :sc_summer, duration: 60_000)

    DyeHandler.settle_events(armed, events)

    assert owner_looks() == [{0, job, 0}, {2, 0, 0}, {2, 0, 0}, {7, 3, 0}]
    assert_received {:visible, %SpriteChange{gid: ^id, type: 0, val: ^job}, exclude_id: ^id}
  end

  test "a look-redrawing status's end shows the base, both hands, the colour and the body",
       %{char_id: id, state: state} do
    armed = arm(state)
    job = armed.game_state.stats.progression.job_id

    DyeHandler.settle_events(armed, [{:sc_summer, :removed}])

    assert owner_looks() == [{0, job, 0}, {2, 2, 0}, {2, 2, 0}, {7, 3, 0}, {13, job, 0}]
    assert_received {:visible, %SpriteChange{gid: ^id, type: 13, val: ^job}, exclude_id: ^id}
  end

  test "a look-redrawing status's start that already ended draws nothing", %{state: state} do
    DyeHandler.settle_events(arm(state), [{:sc_summer, :apply}])

    assert owner_looks() == []
  end

  test "a restored costume shows its loading looks, hands still drawn, before its start looks",
       %{char_id: id, state: state} do
    on_exit(fn -> StatusStorage.remove_status(:player, id, :sc_summer) end)
    armed = arm(state)
    job = armed.game_state.stats.progression.job_id

    {:reply, :ok, _restored} =
      StatusManager.handle_apply_status(:sc_summer, [duration: 60_000, loaded: true], armed)

    loading = [{0, job, 0}, {2, 2, 0}, {2, 2, 0}, {7, 3, 0}, {13, job, 0}]
    starting = [{0, job, 0}, {2, 0, 0}, {2, 0, 0}, {7, 3, 0}]
    assert owner_looks() == loading ++ starting

    StatusStorage.remove_status(:player, id, :sc_summer)

    {:reply, :ok, _started} =
      StatusManager.handle_apply_status(:sc_summer, [duration: 60_000], armed)

    assert owner_looks() == starting
  end

  defp arm(state) do
    sword = %InventoryItem{nameid: 1101, amount: 1, equip: 2, identify: 1}
    state = put_in(state.game_state.stats.progression.job_id, @knight_id)
    put_in(state.game_state.stats.equipment, Stats.equipment_from_inventory([sword]))
  end

  defp owner_looks(acc \\ []) do
    receive do
      {:send, _channel, {:sprite_change, %SpriteChange{type: type, val: val, val2: val2}}} ->
        owner_looks([{type, val, val2} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp session(char_id, color) do
    character = build(:character, id: char_id, account_id: char_id, clothes_color: color)
    %SessionState{connection_pid: self(), game_state: PlayerState.new(character)}
  end

  defp start(state) do
    {:ok, events} =
      Interpreter.apply_status_with_events(
        :player,
        state.game_state.character_id,
        :sc_bunsinjyutsu,
        val1: 1,
        duration: 60_000
      )

    DyeHandler.settle_events(state, events)
  end

  defp expire_and_notify(state) do
    {:ok, events} =
      Interpreter.remove_status_with_events(
        :player,
        state.game_state.character_id,
        :sc_bunsinjyutsu,
        []
      )

    StatusManager.refresh_events(state, events)
  end

  defp owner_palettes(acc \\ []) do
    receive do
      {:send, _channel, {:sprite_change, %SpriteChange{type: 7, val: val}}} ->
        owner_palettes([val | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
