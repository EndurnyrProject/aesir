defmodule Aesir.ZoneServer.Unit.Player.Handlers.DyeHandler do
  @moduledoc """
  Hides the view clothes palette while a dye status (`dye: true`) holds the
  player, and draws it again when that status ends, always in the owner's turn.

  A start over a non-zero view records `{status_id, generation, colour}` in
  `PlayerState.dye` and draws 0. The status may end anywhere (its timer,
  another player's Dispel), so the owner settles the end lazily:
  `reconcile/1` runs before every palette write the owner makes, for every
  committed status event the owner consumes, and after the owner's own
  removals that send no notification. Once storage no longer holds the
  recorded generation, the end runs: a view still at 0 draws the hidden
  colour. A start that replaced the recorded entry in place (a refresh) is not
  an end, so the hidden colour is dropped and a view at 0 stays hidden.

  The start and end of a look-redrawing status (`:send_look`) settle here too,
  in the turn that consumes them. A start the owner still holds shows the base
  sprite, the weapon look twice (once for each hand, both hidden by the
  costume) and the current palette. An end shows the base sprite, the weapon
  look twice, the saved colour capped at the highest palette (whatever the
  view is) and the body sprite. A costume status restored at login shows its
  loading looks first (`restore_looks/3`), drawn before its own costume holds.

  Every draw goes to the player and to every observer.
  """

  alias Aesir.Net.SpriteChange
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Player.Appearance
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit

  @doc """
  Settles committed status events in their order: a dye status's end runs
  through `reconcile/1`, and its start reconciles, then hides a non-zero view.
  A look-redrawing status's start and end reconcile, then show their looks.
  """
  @spec settle_events(SessionState.t(), [Interpreter.status_event()]) :: SessionState.t()
  def settle_events(state, events) do
    send_look = Registry.statuses_with_flag(:send_look)

    Enum.reduce(events, state, fn {status_id, event}, current ->
      cond do
        status_id in send_look -> settle_look(event, status_id, current)
        dye?(status_id) -> settle(event, status_id, current)
        true -> current
      end
    end)
  end

  @doc """
  Runs the end of the recorded dye once its entry has left storage, then
  forgets it. A refresh that replaced the entry forgets it without the end.
  """
  @spec reconcile(SessionState.t()) :: SessionState.t()
  def reconcile(%{game_state: %{dye: {status_id, generation, color}} = gs} = state) do
    case StatusStorage.get_status(:player, gs.character_id, status_id) do
      %StatusEntry{generation: ^generation} -> state
      %StatusEntry{replaced_generation: ^generation} -> forget(state, gs)
      _ended -> end_dye(state, gs, color)
    end
  end

  def reconcile(state), do: state

  @typedoc "Looks a restored costume status shows as it loads, keyed by that status."
  @type restore_looks :: {atom(), [{non_neg_integer(), integer(), integer()}]} | nil

  @doc """
  The looks a costume status restored at login (`loaded: true`) shows as it
  loads, read before the application so its own costume does not hide the
  hands yet: the base sprite, the weapon look twice, the view palette and the
  body sprite. `nil` for any other application.
  """
  @spec restore_looks(PlayerState.t(), atom(), keyword()) :: restore_looks()
  def restore_looks(gs, status_id, params) do
    if Keyword.get(params, :loaded, false) and costume_status?(status_id) do
      looks = [base(gs) | hands(gs)] ++ [{LookType.clothes_color(), gs.view_clothes_color, 0}]
      {status_id, looks ++ [{LookType.body2(), job_id(gs), 0}]}
    end
  end

  @doc "Shows `restore_looks/3`'s looks once the committed events started that status."
  @spec show_restore_looks(SessionState.t(), restore_looks(), [Interpreter.status_event()]) ::
          SessionState.t()
  def show_restore_looks(state, {status_id, looks}, events) do
    if {status_id, :apply} in events, do: show(state, state.game_state, looks)
    state
  end

  def show_restore_looks(state, nil, _events), do: state

  defp costume_status?(status_id) do
    case Registry.get_definition(status_id) do
      %{option: option} when not is_nil(option) ->
        option |> List.wrap() |> Enum.map(&Option.id/1) |> Enum.any?(&Appearance.costume?/1)

      _definition ->
        false
    end
  end

  defp dye?(status_id), do: match?(%{dye: true}, Registry.get_definition(status_id))

  defp settle(:removed, _status_id, state), do: reconcile(state)
  defp settle(:apply, status_id, state), do: state |> reconcile() |> hide(status_id)

  defp hide(%SessionState{game_state: %PlayerState{view_clothes_color: 0}} = state, _status_id),
    do: state

  defp hide(%SessionState{game_state: gs} = state, status_id) do
    case StatusStorage.get_status(:player, gs.character_id, status_id) do
      %StatusEntry{generation: generation} ->
        draw(state, %{gs | dye: {status_id, generation, gs.view_clothes_color}}, 0)

      nil ->
        state
    end
  end

  defp settle_look(:removed, _status_id, state), do: redraw(state)

  defp settle_look(:apply, status_id, state) do
    %{game_state: gs} = state = reconcile(state)

    if StatusStorage.has_status?(:player, gs.character_id, status_id) do
      show(
        state,
        gs,
        [base(gs) | hands(gs)] ++ [{LookType.clothes_color(), gs.view_clothes_color, 0}]
      )
    end

    state
  end

  defp redraw(state) do
    %{game_state: gs} = state = reconcile(state)
    show(state, gs, [base(gs) | hands(gs)])
    %{game_state: drawn} = state = draw(state, gs, LookType.cap_clothes_color(gs.clothes_color))
    show(state, drawn, [{LookType.body2(), job_id(drawn), 0}])
    state
  end

  defp base(gs), do: {LookType.base(), job_id(gs), 0}

  defp job_id(gs), do: gs.stats.progression.job_id

  # Each hand redraws the shared weapon look, which carries both hands.
  defp hands(gs) do
    %{weapon: {weapon, shield}} =
      Appearance.look_views(gs.stats.equipment, StatusDisplay.player_option(gs))

    look = {LookType.weapon(), weapon, shield}
    [look, look]
  end

  defp forget(state, gs), do: StateCommit.commit(state, %{gs | dye: nil})

  defp end_dye(state, %PlayerState{view_clothes_color: 0} = gs, color),
    do: draw(state, %{gs | dye: nil}, color)

  defp end_dye(state, gs, _color), do: forget(state, gs)

  defp draw(state, gs, color) do
    new_gs = %{gs | view_clothes_color: color}
    show(state, new_gs, [{LookType.clothes_color(), color, 0}])
    StateCommit.commit(state, new_gs)
  end

  defp show(state, gs, looks) do
    Enum.each(looks, fn {type, val, val2} ->
      sprite = %SpriteChange{gid: gs.character_id, type: type, val: val, val2: val2}
      MessageRouter.send_to(state.connection_pid, sprite)
      Broadcast.to_visible_players(gs, sprite, exclude_id: gs.character_id)
    end)
  end
end
