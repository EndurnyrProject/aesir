defmodule Aesir.ZoneServer.Constants.ObjectType do
  @moduledoc """
  Constants for entity object types used in network packets.

  These values determine how the client renders and handles different entity types.
  """

  @doc """
  Player/PC object type.
  Used for player characters in notification packets.
  """
  @spec pc() :: 0x0
  def pc, do: 0x0

  @doc """
  NPC object type.
  Used for non-player characters and interactive objects.
  """
  @spec npc() :: 0x1
  def npc, do: 0x1

  @doc """
  Mob/Monster object type.
  Used for monsters and hostile creatures.
  This is the critical value needed for proper mob visibility.
  """
  @spec mob() :: 0x5
  def mob, do: 0x5

  @doc """
  Pet object type.
  Used for player pets and companions.
  """
  @spec pet() :: 0x2
  def pet, do: 0x2

  @doc """
  Homunculus object type.
  Used for homunculus creatures.
  """
  @spec homunculus() :: 0x6
  def homunculus, do: 0x6
end
