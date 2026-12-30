defmodule Aesir.Commons.InterServer.PubSub do
  @moduledoc """
  Cluster-wide Phoenix PubSub messages between servers: account kicks and
  server-wide announcements.
  """

  @pubsub_name Aesir.PubSub

  @announce_topic "servers:announce"

  @doc """
  Sends a kick to the connections serving `account_id`, forcing them to
  disconnect. Used to prevent duplicate logins by terminating the first
  connection when a second login attempt is detected. Only that account's
  connections receive it (`subscribe_to_kicks/1`).
  """
  @spec broadcast_kick_connection(account_id :: non_neg_integer(), reason :: atom()) :: :ok
  def broadcast_kick_connection(account_id, reason) do
    event = %{
      event: "kick_connection",
      account_id: account_id,
      reason: reason,
      node: Node.self(),
      timestamp: DateTime.utc_now()
    }

    Phoenix.PubSub.broadcast(@pubsub_name, kick_topic(account_id), {:player_event, event})
  end

  @doc """
  Subscribes the caller to the kicks addressed to `account_id`.
  """
  @spec subscribe_to_kicks(non_neg_integer()) :: :ok | {:error, term()}
  def subscribe_to_kicks(account_id) do
    Phoenix.PubSub.subscribe(@pubsub_name, kick_topic(account_id))
  end

  @doc "Stops delivery to the former session once the account has moved."
  @spec unsubscribe_from_kicks(non_neg_integer()) :: :ok
  def unsubscribe_from_kicks(account_id),
    do: Phoenix.PubSub.unsubscribe(@pubsub_name, kick_topic(account_id))

  defp kick_topic(account_id), do: "players:kick:#{account_id}"

  # Server-Wide Announcements

  @doc """
  Broadcasts a server-wide announcement, e.g. a flagged refine outcome, a WoE
  notice, or a GM broadcast. Every zone `Coordinator` subscribes to this topic
  and relays `message` to its local players.
  """
  @spec server_announce(term()) :: :ok
  def server_announce(message) do
    event = %{
      event: "server_announce",
      message: message,
      node: Node.self(),
      timestamp: DateTime.utc_now()
    }

    Phoenix.PubSub.broadcast(@pubsub_name, @announce_topic, {:server_announce, event})
  end

  @doc """
  Publishes a fully-built broadcast packet for global fan-out. Every zone
  `Coordinator` subscribes to this topic and delivers `packet` to the players
  on its own map, reaching every online player exactly once without a central
  roster scan.
  """
  @spec broadcast_announcement(term()) :: :ok
  def broadcast_announcement(packet) do
    Phoenix.PubSub.broadcast(@pubsub_name, @announce_topic, {:announcement, packet})
  end

  @doc """
  Subscribes the caller to server-wide announcements.
  """
  def subscribe_to_announcements do
    Phoenix.PubSub.subscribe(@pubsub_name, @announce_topic)
  end
end
