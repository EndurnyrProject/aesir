defmodule Aesir.ZoneServer.Unit.Player.Handlers.ViewPaletteHandlerTest do
  @moduledoc """
  The view clothes palette: the client draws the view, while `setlook 7`,
  `getlook(7)`, a job change, a load and a look-redrawing status's end work
  from the persisted colour.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.Factory, only: [build: 2]

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SpriteChange
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Helpers
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl.Visuals
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SpawnView
  alias Aesir.ZoneServer.Unit.UnitRegistry

  {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
  @knight_id knight_id

  setup :set_mimic_from_context

  setup do
    test_pid = self()
    char_id = System.unique_integer([:positive])

    stub(UnitRegistry, :update_unit_state, fn :player, ^char_id, _game_state -> :ok end)

    stub(Broadcast, :to_visible_players, fn _game_state, packet, opts ->
      send(test_pid, {:visible, packet, opts})
      :ok
    end)

    stub(Broadcast, :to_player, fn ^char_id, packet ->
      send(test_pid, {:to_player, packet})
      :ok
    end)

    stub(CharacterPersistence, :update_character, fn ^char_id, attrs, _opts ->
      send(test_pid, {:persisted, attrs})
      {:ok, %Character{}}
    end)

    character = build(:character, id: char_id, account_id: char_id, clothes_color: 3)
    state = %SessionState{connection_pid: self(), game_state: PlayerState.new(character)}
    hidden = %{state | game_state: %{state.game_state | view_clothes_color: 0}}

    %{char_id: char_id, state: state, hidden: hidden}
  end

  test "the spawn view draws the view palette, not the saved one", %{hidden: hidden} do
    assert SpawnView.build(hidden.game_state).body_palette == 0
  end

  test "setlook 7 over a hidden view writes both colours and persists only the saved one",
       %{char_id: char_id, hidden: hidden} do
    {{:ok, game_state}, _relooked} = ScriptEffectHandler.apply_op({:set_look, 7, 5}, hidden)

    assert {game_state.clothes_color, game_state.view_clothes_color} == {5, 5}
    assert_received {:persisted, attrs}
    assert attrs == %{clothes_color: 5}
    assert_received {:visible, %SpriteChange{gid: ^char_id, type: 7, val: 5}, _opts}
  end

  test "getlook(7) reads the saved colour while the view is hidden", %{hidden: hidden} do
    assert Visuals.getlook(struct(Ctx, game_state: hidden.game_state), 7) == 3
  end

  test "a load caps the saved looks and draws the capped palette" do
    character = build(:character, hair: 50, hair_color: 9, clothes_color: 9)
    game_state = PlayerState.new(character)

    assert {game_state.hair, game_state.hair_color} == {42, 8}
    assert {game_state.clothes_color, game_state.view_clothes_color} == {7, 7}
    assert Visuals.getlook(struct(Ctx, game_state: game_state), 7) == 7
  end

  describe "a job change" do
    setup %{char_id: char_id} do
      stub(UnitRegistry, :get_unit_info, fn :player, ^char_id -> {:error, :not_found} end)
      :ok
    end

    test "always sends the clothes palette, even when the view already shows it",
         %{char_id: char_id, state: state} do
      {:ok, changed} = ProgressionHandler.apply_job_change(@knight_id, state)

      assert changed.game_state.view_clothes_color == 3
      assert_received {:to_player, %SpriteChange{gid: ^char_id, type: 7, val: 3}}
      assert_received {:visible, %SpriteChange{gid: ^char_id, type: 7, val: 3}, _opts}
    end

    test "resets a hidden view to the saved colour, capped at palette 7",
         %{char_id: char_id, hidden: hidden} do
      {:ok, changed} = ProgressionHandler.apply_job_change(@knight_id, hidden)

      assert changed.game_state.view_clothes_color == 3
      assert_received {:to_player, %SpriteChange{gid: ^char_id, type: 7, val: 3}}

      bright = %{hidden | game_state: %{hidden.game_state | clothes_color: 9}}
      {:ok, capped} = ProgressionHandler.apply_job_change(@knight_id, bright)

      assert capped.game_state.view_clothes_color == 7
      assert capped.game_state.clothes_color == 9
    end
  end

  describe "a look-redrawing status's end" do
    test "shows the saved colour over a hidden view, capped at palette 7",
         %{char_id: char_id, hidden: hidden} do
      bright = %{hidden | game_state: %{hidden.game_state | clothes_color: 9}}

      {:noreply, redrawn} = ScriptEffectHandler.handle_redraw_palette(bright)

      assert redrawn.game_state.view_clothes_color == 7
      assert redrawn.game_state.clothes_color == 9

      assert_received {:send, _channel,
                       {:sprite_change, %SpriteChange{gid: ^char_id, type: 7, val: 7}}}

      assert_received {:visible, %SpriteChange{gid: ^char_id, type: 7, val: 7},
                       exclude_id: ^char_id}

      refute_received {:persisted, _attrs}
    end

    test "is cast to a player holder's session, and a mob or absent holder has nothing to redraw",
         %{char_id: char_id, state: state} do
      stub(UnitRegistry, :get_unit, fn :player, ^char_id ->
        {:ok, {PlayerState, state.game_state, self()}}
      end)

      assert Helpers.redraw_palette({:player, char_id}) == :ok
      assert_received {:"$gen_cast", {:appearance, :redraw_palette}}

      stub(UnitRegistry, :get_unit, fn :player, ^char_id -> {:error, :not_found} end)

      assert Helpers.redraw_palette({:player, char_id}) == :ok
      assert Helpers.redraw_palette({:mob, char_id}) == :ok
      refute_received {:"$gen_cast", _message}
    end
  end
end
