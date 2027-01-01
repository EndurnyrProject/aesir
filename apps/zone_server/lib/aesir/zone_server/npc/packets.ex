defmodule Aesir.ZoneServer.Npc.Packets do
  @moduledoc """
  Pure builders for the wire packets that make a static NPC placement appear
  or disappear on a client (`UnitSpawn`/`UnitDespawn`), keyed by the
  placement's synthetic `Npc.Registry.entity_id/1`, and the spawn packet of a
  warp portal (`warp_spawn_packet/1`).

  Shared by the per-player visibility diff (`MovementHandler`, which sends to
  one player at a time) and `Npc.Session`'s enable/disable/hide transition
  broadcasts (which push the same packet to every player in range), so both
  build the identical packet for the same placement instead of duplicating
  the field list.

  An invisible placement (a `-1` sprite event NPC) has no packet: `spawn_packet/1`
  answers `:invisible` and `visible?/1` reports `false`, so callers never put an
  event NPC on a client's screen.
  """

  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Constants.ObjectType
  alias Aesir.ZoneServer.Guild.Identity, as: GuildIdentity
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.Warp

  @doc """
  Whether `entry` renders on a client.

  A placement with no client view (`Placement.invisible?/1`) stays invisible
  unless a display override assigns it a sprite, which is the reference's
  `setnpcdisplay` class change: assigning a view to an invisible event NPC
  makes it visible.
  """
  @spec visible?(NpcRegistry.entry()) :: boolean()
  def visible?({_module, %Placement{} = placement}) do
    {sprite, _name, _size} = display(placement)
    sprite >= 0
  end

  @doc """
  Builds the spawn packet for an NPC entry, keyed by its placement's entity id.

  Returns `:invisible` for a placement with no client view, so callers never
  send a spawn for an event NPC that the client must not see.
  """
  @spec spawn_packet(NpcRegistry.entry()) :: UnitSpawn.t() | :invisible
  def spawn_packet({module, %Placement{} = placement}) do
    entity_id = NpcRegistry.entity_id(placement)
    {sprite, name, size} = display(placement)

    if sprite < 0 do
      :invisible
    else
      {guild_id, guild_name, emblem_id} = GuildIdentity.resolve(npc_guild_id(module, placement))

      %UnitSpawn{
        object_type: ObjectType.npc(),
        aid: entity_id,
        gid: entity_id,
        speed: 0,
        body_state: 0,
        health_state: 0,
        effect_state: 0,
        job: sprite,
        head: 0,
        weapon: 0,
        shield: 0,
        accessory: 0,
        accessory2: 0,
        accessory3: 0,
        head_palette: 0,
        body_palette: 0,
        head_dir: 0,
        robe: 0,
        guild_id: guild_id,
        guild_name: guild_name,
        emblem_id: emblem_id,
        sex: 0,
        x: placement.x,
        y: placement.y,
        dir: placement.dir,
        clevel: 0,
        max_hp: 0,
        hp: 0,
        is_boss: false,
        name: name,
        size: display_size(size),
        moving: false
      }
    end
  end

  @doc """
  Builds the spawn packet for a warp portal, keyed by its
  `Warp.Registry.entity_id/1`.
  """
  @spec warp_spawn_packet(Warp.t()) :: UnitSpawn.t()
  def warp_spawn_packet(%Warp{} = warp) do
    entity_id = Warp.Registry.entity_id(warp)

    %UnitSpawn{
      object_type: ObjectType.npc(),
      aid: entity_id,
      gid: entity_id,
      speed: 0,
      body_state: 0,
      health_state: 0,
      effect_state: 0,
      job: warp.sprite,
      head: 0,
      weapon: 0,
      shield: 0,
      accessory: 0,
      accessory2: 0,
      accessory3: 0,
      head_palette: 0,
      body_palette: 0,
      head_dir: 0,
      robe: 0,
      guild_id: 0,
      sex: 0,
      x: warp.x,
      y: warp.y,
      dir: warp.dir,
      clevel: 0,
      max_hp: 0,
      hp: 0,
      is_boss: false,
      name: warp.name,
      moving: false
    }
  end

  # The appearance a client would receive: the placement's own view unless a
  # display override replaced it. `size` stays 0 when nothing overrode it.
  @spec display(Placement.t()) :: {integer(), String.t(), non_neg_integer()}
  defp display(%Placement{} = placement) do
    case NpcSession.display_override(NpcRegistry.entity_id(placement)) do
      {sprite, name, size} -> {sprite || placement.sprite, name || placement.name, size}
      nil -> {placement.sprite, placement.name, 0}
    end
  end

  # A module without `guild_id/1` displays no guild emblem.
  @spec npc_guild_id(module(), Placement.t()) :: non_neg_integer()
  defp npc_guild_id(module, placement) do
    if function_exported?(module, :guild_id, 1) do
      module.guild_id(placement)
    else
      0
    end
  end

  # The runtime keeps the display size as rAthena's integer (0/1/2); it is
  # converted to the wire enum at the packet boundary.
  @spec display_size(non_neg_integer()) ::
          :DISPLAY_SIZE_NORMAL | :DISPLAY_SIZE_SMALL | :DISPLAY_SIZE_BIG
  defp display_size(0), do: :DISPLAY_SIZE_NORMAL
  defp display_size(1), do: :DISPLAY_SIZE_SMALL
  defp display_size(2), do: :DISPLAY_SIZE_BIG
  defp display_size(_), do: :DISPLAY_SIZE_NORMAL

  @doc "Builds the vanish packet for an NPC's entity id."
  @spec vanish_packet(non_neg_integer()) :: UnitDespawn.t()
  def vanish_packet(entity_id) do
    %UnitDespawn{gid: entity_id, reason: DespawnReason.out_of_sight()}
  end
end
