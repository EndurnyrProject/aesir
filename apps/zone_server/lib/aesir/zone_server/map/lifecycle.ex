defmodule Aesir.ZoneServer.Map.Lifecycle do
  @moduledoc """
  Typed Phoenix PubSub facade for maps starting and stopping on this node.

  The events are node-local: a map running here is a per-node fact, so a peer
  node finishing its own boot must not re-seed this node's castles.
  """

  @topic "map:lifecycle"

  @doc "Subscribes the calling process to map lifecycle events."
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(Aesir.PubSub, @topic)

  @doc """
  Publishes that the boot-time map coordinator sweep has finished, to
  subscribers on this node only.
  """
  @spec publish_initialized() :: :ok | {:error, term()}
  def publish_initialized do
    Phoenix.PubSub.local_broadcast(Aesir.PubSub, @topic, {:map_lifecycle, :initialized})
  end

  @doc "Publishes that `map` runs on this node and its NPCs are initialized."
  @spec publish_started(String.t()) :: :ok | {:error, term()}
  def publish_started(map) do
    Phoenix.PubSub.local_broadcast(Aesir.PubSub, @topic, {:map_lifecycle, {:started, map}})
  end

  @doc "Publishes that `map` stopped running on this node and its state is gone."
  @spec publish_stopped(String.t()) :: :ok | {:error, term()}
  def publish_stopped(map) do
    Phoenix.PubSub.local_broadcast(Aesir.PubSub, @topic, {:map_lifecycle, {:stopped, map}})
  end
end
