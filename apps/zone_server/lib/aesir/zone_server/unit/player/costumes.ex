defmodule Aesir.ZoneServer.Unit.Player.Costumes do
  @moduledoc """
  Whether a player's worn costume items (the costume head and garment slots)
  are drawn.

  A costume item is drawn over the ordinary headgear or garment, except on a
  `nocostume` map or while the player hides its costumes
  (`PlayerState.hide_costumes`, saved on the character). The ordinary equipment
  is drawn then. `Appearance` draws whatever costume slots the equipment it is
  given holds, so every look is built from `shown_equipment/2`.
  """

  alias Aesir.Net.PlayerSettingState
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.WeaponTypes
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Appearance
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment

  @doc "`equipment` as it is drawn on the player: without its costume slots while they are hidden."
  @spec shown_equipment(Equipment.t(), PlayerState.t(), MapFlags.reader()) :: Equipment.t()
  def shown_equipment(
        %Equipment{} = equipment,
        %PlayerState{} = game_state,
        flag? \\ &MapFlags.get/2
      ) do
    if game_state.hide_costumes or flag?.(game_state.map_name, :nocostume),
      do: undressed(equipment),
      else: equipment
  end

  @doc """
  The looks the player wears now, keyed by the `Character` field each is saved
  in. The weapon is its type (`WeaponTypes.get_wielded_id/1`), not its sprite. A
  head or robe look a script set (`setlook`) replaces the worn one until logout.
  The logout reads the map's flag with `Handoff.flag_reader/1`.
  """
  @spec worn_looks(PlayerState.t(), MapFlags.reader()) :: %{
          weapon: non_neg_integer(),
          shield: non_neg_integer(),
          head_top: non_neg_integer(),
          head_mid: non_neg_integer(),
          head_bottom: non_neg_integer(),
          robe: non_neg_integer()
        }
  def worn_looks(
        %PlayerState{stats: %{equipment: equipment}} = game_state,
        flag? \\ &MapFlags.get/2
      ) do
    shown = shown_equipment(equipment, game_state, flag?)

    %{
      weapon: equipment |> Stats.wielded_weapon_types() |> WeaponTypes.get_wielded_id(),
      shield: Appearance.shield_view(equipment),
      head_top: Appearance.head_top_view(shown),
      head_mid: set_look(game_state.head_mid, Appearance.head_mid_view(shown)),
      head_bottom: set_look(game_state.head_bottom, Appearance.head_bottom_view(shown)),
      robe: set_look(game_state.robe, Appearance.robe_view(shown))
    }
  end

  @doc """
  Hides or shows the player's costumes: saves the choice, redraws the looks it
  changes for the player and everyone who sees it, and confirms it.
  """
  @spec set_hidden(SessionState.t(), boolean()) :: SessionState.t()
  def set_hidden(%{game_state: previous} = state, hidden?) do
    game_state = %{previous | hide_costumes: hidden?}
    gid = game_state.character_id
    equipment = game_state.stats.equipment

    CharacterPersistence.update_character(gid, %{hide_costumes: hidden?}, async: true)
    state = StateCommit.commit(state, game_state)

    gid
    |> Appearance.diff(
      shown_equipment(equipment, previous),
      shown_equipment(equipment, game_state)
    )
    |> Enum.each(fn look ->
      MessageRouter.send_to(state.connection_pid, look)
      Broadcast.to_visible_players(game_state, look, exclude_id: gid)
    end)

    send_setting(state.connection_pid, game_state)
    state
  end

  @doc "Tells the player whether its costumes are hidden."
  @spec send_setting(pid(), PlayerState.t()) :: :ok
  def send_setting(connection_pid, %PlayerState{hide_costumes: hidden?}) do
    MessageRouter.send_to(connection_pid, %PlayerSettingState{
      setting: :PLAYER_SETTING_HIDE_COSTUMES,
      enabled: hidden?
    })

    :ok
  end

  @doc """
  Sends a player wearing a costume item its own head and robe looks. The map it
  loaded may draw costumes where the last one did not, and a player never
  receives its own spawn.
  """
  @spec send_looks(pid(), PlayerState.t()) :: :ok
  def send_looks(connection_pid, %PlayerState{stats: %{equipment: equipment}} = game_state) do
    if undressed(equipment) != equipment do
      game_state.character_id
      |> Appearance.costume_looks(shown_equipment(equipment, game_state))
      |> Enum.each(&MessageRouter.send_to(connection_pid, &1))
    end

    :ok
  end

  defp set_look(0, worn), do: worn
  defp set_look(set, _worn), do: set

  defp undressed(equipment) do
    %{
      equipment
      | costume_head_top: nil,
        costume_head_mid: nil,
        costume_head_low: nil,
        costume_garment: nil
    }
  end
end
