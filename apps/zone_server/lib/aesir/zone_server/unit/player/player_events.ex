defmodule Aesir.ZoneServer.Unit.Player.PlayerEvents do
  @moduledoc """
  Sends events about a player to that player's session, on any node.

  `notify/2` carries what other processes tell a player (kill rewards, heals,
  status changes, GM commands). The named functions announce facts about what a
  subsystem just did to a player ("inventory changed", "quest log changed"), not
  instructions to the session, which reacts by re-evaluating quest-icon bubbles
  and, for inventory changes, reconciling statuses derived from equipped items.

  Each event goes once to the session the `Directory` names and arrives there as
  a `handle_info` message, also when the owning session itself sends it.
  """

  alias Aesir.ZoneServer.Unit.Player.Directory

  @doc "Announces a committed inventory, equipment, or equipment-break change."
  @spec inventory_changed(non_neg_integer()) :: :ok
  def inventory_changed(char_id), do: notify(char_id, :inventory_changed)

  @doc "Announces that the player's base/job level or job class changed."
  @spec progression_changed(non_neg_integer()) :: :ok
  def progression_changed(char_id), do: notify(char_id, :progression_changed)

  @doc "Announces that the player's quest log changed."
  @spec quest_changed(non_neg_integer()) :: :ok
  def quest_changed(char_id), do: notify(char_id, :quest_changed)

  @doc "Announces that a player script variable (char/temp) changed."
  @spec vars_changed(non_neg_integer()) :: :ok
  def vars_changed(char_id), do: notify(char_id, :vars_changed)

  @doc "Sends `event` once to the player's session. An offline player is ignored."
  @spec notify(pos_integer(), term()) :: :ok
  def notify(char_id, event) do
    with {:error, :not_online} <- Directory.send(char_id, event), do: :ok
  end
end
