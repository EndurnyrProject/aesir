defmodule Aesir.ZoneServer.Script.Dsl.Visuals do
  @moduledoc """
  Appearance and client-effect buildins for the script DSL: look reads/writes,
  special effects, viewpoint markers, quest-info icons, cutins, sound effects,
  the book reader, client navigation, NPC emotes, and full unequip.

  Imported into scripts via the `Aesir.ZoneServer.Script.Dsl` facade.
  """

  import Aesir.ZoneServer.Script.Dsl.Internal,
    only: [apply_op: 2, no_player!: 2]

  require Logger

  alias Aesir.Net.Cutin
  alias Aesir.Net.ReadBook
  alias Aesir.Net.SoundEffect
  alias Aesir.Net.Viewpoint
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Emotion
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.QuestInfo, as: NpcQuestInfo
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Player.Costumes
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # One past the last emotion id the reference accepts.
  @et_max Emotion.id(:max)

  @doc """
  Returns the attached player's current look value for a rAthena look type
  (rAthena `getlook`). Hair and colours read the persisted character
  appearance; the weapon, shield, head and robe slots read what the player
  wears now (`Costumes.worn_looks/1`, the weapon as its type). Look
  types with no Aesir representation (`LOOK_SHOES`, `LOOK_BODY`,
  `LOOK_BODY2`, unknown ids) return `-1`, matching rAthena's fallback for
  unhandled types.
  """
  @spec getlook(Ctx.t(), non_neg_integer()) :: integer()
  def getlook(%Ctx{game_state: nil} = ctx, _type), do: no_player!(ctx, "getlook/2")

  def getlook(%Ctx{game_state: gs}, type) do
    case type do
      2 -> Costumes.worn_looks(gs).weapon
      3 -> Costumes.worn_looks(gs).head_bottom
      4 -> Costumes.worn_looks(gs).head_top
      5 -> Costumes.worn_looks(gs).head_mid
      8 -> Costumes.worn_looks(gs).shield
      12 -> Costumes.worn_looks(gs).robe
      _ -> cosmetic_look(gs, type)
    end
  end

  # Persisted appearance fields; any other look type has no Aesir state and
  # reads as `-1` (rAthena's unhandled-type fallback).
  defp cosmetic_look(gs, type) do
    case type do
      1 -> gs.hair
      6 -> gs.hair_color
      7 -> gs.clothes_color
      _ -> -1
    end
  end

  @doc """
  Sets one of the player's persisted look values (rAthena `setlook`),
  routed through the single-writer session so the Character is persisted and
  the new look is pushed to the player and nearby observers. Supported look
  types are exactly the appearance fields the Character stores: `LOOK_HAIR`
  (1), `LOOK_HEAD_BOTTOM` (3), `LOOK_HEAD_MID` (5), `LOOK_HAIR_COLOR` (6),
  `LOOK_CLOTHES_COLOR` (7) and `LOOK_ROBE` (12). Hair/color values are
  clamped to the shipped client configuration (style 0-42, hair color 0-8,
  cloth color 0-7); other slots clamp to non-negative. Equipment-driven
  slots and no-op types are ignored, mirroring rAthena's own `LOOK_SHOES`
  no-op.
  """
  @spec setlook(Ctx.t(), non_neg_integer(), integer()) :: Ctx.t()
  def setlook(%Ctx{status: {:error, _}} = ctx, _type, _value), do: ctx
  def setlook(%Ctx{game_state: nil} = ctx, _type, _value), do: Ctx.halt(ctx, :no_player)

  def setlook(%Ctx{} = ctx, type, value) when type in [1, 3, 5, 6, 7, 12],
    do: apply_op(ctx, {:set_look, type, clamp_look(type, value)})

  def setlook(%Ctx{} = ctx, type, _value) do
    Logger.warning("setlook: no settable state for look type #{inspect(type)}, ignoring")
    ctx
  end

  # Hair style, hair colour and clothes colour clamp to the shipped client
  # configuration's 0..42, 0..8 and 0..7 ranges.
  # The remaining settable slots have no upper bound but must be non-negative
  # for the uint32 `SpriteChange` field.
  defp clamp_look(1, value), do: LookType.cap_hair(value)
  defp clamp_look(6, value), do: LookType.cap_hair_color(value)
  defp clamp_look(7, value), do: LookType.cap_clothes_color(value)
  defp clamp_look(_type, value), do: max(value, 0)

  @doc """
  Plays a one-shot `EF_*` visual effect on the player, shown to every player in
  view range (rAthena `specialeffect2`).

  `effect` is an `:ef_*` atom or a raw numeric effect id. Purely cosmetic, so
  the context is returned unchanged and a detached ctx (no player to originate
  the effect from) is a silent no-op rather than a halt — a missing sprite
  burst must never abort the surrounding script.
  """
  @spec specialeffect2(Ctx.t(), atom() | non_neg_integer()) :: Ctx.t()
  def specialeffect2(%Ctx{status: {:error, _}} = ctx, _effect), do: ctx
  def specialeffect2(%Ctx{game_state: nil} = ctx, _effect), do: ctx

  def specialeffect2(%Ctx{} = ctx, effect) do
    args = [{:player, ctx.char_id}, effect, :area]
    _ = Ctx.on_player_node(ctx, SpecialEffect, :play, args)
    ctx
  end

  @doc """
  Plays a one-shot `EF_*` visual effect anchored on the NPC running the script,
  shown to every player in view range of the NPC's placement (rAthena
  `specialeffect`).

  `effect` is an `:ef_*` atom or a raw numeric effect id. `target` narrows the
  audience: `:area` (default) is every player in view range, `:self` is only the
  invoking player. `npc_name` re-anchors the effect on the NPC with that unique
  name (rAthena's fourth argument; a display name that is not also the unique
  name matches nothing). An unknown name fails the command, as in the reference,
  and the script goes on.

  Purely cosmetic, so the context is returned unchanged and a detached ctx (no
  `npc_gid` to originate the effect from) is a silent no-op rather than a halt —
  a missing sprite burst must never abort the surrounding script. Resolves the
  NPC's position through `SpatialIndex`, the same anchor `emotion/2` uses.
  """
  @spec specialeffect(
          Ctx.t(),
          atom() | non_neg_integer(),
          :area | :self,
          String.t() | nil
        ) :: Ctx.t()
  def specialeffect(ctx, effect, target \\ :area, npc_name \\ nil)

  def specialeffect(%Ctx{status: {:error, _}} = ctx, _effect, _target, _npc_name), do: ctx

  def specialeffect(%Ctx{} = ctx, effect, target, npc_name) do
    case effect_anchor(ctx, npc_name) do
      {:ok, gid} ->
        play_effect(ctx, gid, effect, target)
        ctx

      :error ->
        Ctx.fail(ctx, :specialeffect, {:unknown_npc, npc_name})
    end
  end

  # The running NPC, or the named one; `nil` when the script has neither to anchor on.
  defp effect_anchor(%Ctx{npc_gid: gid}, nil), do: {:ok, gid}

  defp effect_anchor(_ctx, npc_name) do
    case NpcRegistry.by_name(npc_name) do
      [{_module, placement} | _] -> {:ok, NpcRegistry.entity_id(placement)}
      [] -> :error
    end
  end

  defp play_effect(_ctx, nil, _effect, _target), do: :ok

  defp play_effect(%Ctx{char_id: char_id}, gid, effect, :self) do
    if char_id, do: SpecialEffect.play({:npc, gid}, effect, {:player, char_id})
    :ok
  end

  defp play_effect(_ctx, gid, effect, _area), do: SpecialEffect.play({:npc, gid}, effect, :area)

  @doc """
  Places a marker on the invoking player's minimap (rAthena `viewpoint`,
  packet `ZC_COMPASS`). `type` is the action (`0` display the mark for 15
  seconds / `1` display the mark until dead or teleported / `2` remove the
  mark), `x`/`y` the cell, `id` the marker slot, and `color` a `0xRRGGBB`
  value.

  Sent only to the invoking player, so a detached ctx (no player to send to)
  is a silent no-op rather than a halt — a missing marker must never abort the
  surrounding script. The marker is anchored on the running NPC (`npc_gid`), or
  `0` when the script has none (an item/floating context).
  """
  @spec viewpoint(Ctx.t(), integer(), integer(), integer(), integer(), integer()) :: Ctx.t()
  def viewpoint(%Ctx{status: {:error, _}} = ctx, _type, _x, _y, _id, _color), do: ctx
  def viewpoint(%Ctx{char_id: nil} = ctx, _type, _x, _y, _id, _color), do: ctx

  def viewpoint(%Ctx{char_id: char_id, npc_gid: gid} = ctx, type, x, y, id, color) do
    Broadcast.to_player(char_id, %Viewpoint{
      npc_id: gid || 0,
      type: type,
      x: x,
      y: y,
      id: id,
      color: color
    })

    ctx
  end

  @doc """
  Registers a quest-icon bubble on the running NPC (rAthena `questinfo`,
  packet `ZC_QUEST_NOTIFY_EFFECT`). Called from an `OnInit` handler with no
  player attached: it records the icon on the NPC's `npc_gid` rather than
  sending anything, and `Aesir.ZoneServer.Unit.Player.QuestInfoView` later
  evaluates it per player.

  `icon` is an `e_questinfo_types` value (`QTYPE_*`, `9999` clears), `color` an
  `e_questinfo_markcolor` value (`QMARK_*`, default `0`/none), and `condition`
  an optional `(Ctx.t() -> boolean())` predicate evaluated against each
  player's state (a bubble with no condition always shows). Multiple calls on
  one NPC accumulate in declaration order; the first passing entry wins.

  A no-op on a halted ctx or one with no NPC (`npc_gid` nil). On a floating NPC
  (on no map) the command fails and the script goes on, as the reference's
  `nd->m == -1` check.
  """
  @spec questinfo(
          Ctx.t(),
          non_neg_integer(),
          non_neg_integer(),
          (Ctx.t() -> boolean()) | nil
        ) :: Ctx.t()
  def questinfo(ctx, icon, color \\ 0, condition \\ nil)
  def questinfo(%Ctx{status: {:error, _}} = ctx, _icon, _color, _condition), do: ctx
  def questinfo(%Ctx{npc_gid: nil} = ctx, _icon, _color, _condition), do: ctx

  def questinfo(%Ctx{npc_gid: gid} = ctx, icon, color, condition) do
    case NpcRegistry.current_for_unit(gid) do
      {:ok, {_module, %Placement{map: nil}}} ->
        Ctx.fail(ctx, :questinfo, :floating_npc)

      {:ok, {_module, placement}} ->
        NpcQuestInfo.register(
          gid,
          placement.map,
          placement.x,
          placement.y,
          icon,
          color,
          condition
        )

        ctx

      :error ->
        ctx
    end
  end

  @doc """
  Shows a cutscene illustration overlay on the invoking player's screen
  (rAthena `cutin`, packet `ZC_SHOW_IMAGE`). `image` is the illustration
  bitmap name (empty with `type` `255` clears every displayed cutin); `type`
  is the position (`0` bottom-left / `1` bottom-mid / `2` bottom-right /
  `3`-`4` centered / `255` clear).

  Sent only to the invoking player, so a detached ctx (no player to send to)
  is a silent no-op rather than a halt — a missing illustration must never
  abort the surrounding script.
  """
  @spec cutin(Ctx.t(), String.t(), non_neg_integer()) :: Ctx.t()
  def cutin(%Ctx{status: {:error, _}} = ctx, _image, _type), do: ctx
  def cutin(%Ctx{char_id: nil} = ctx, _image, _type), do: ctx

  def cutin(%Ctx{char_id: char_id} = ctx, image, type) do
    Broadcast.to_player(char_id, %Cutin{image: image, type: type})
    ctx
  end

  @doc """
  Opens the book reader window on the invoking player's screen (script
  `readbook <book id>,<page>`, packet `ZC_READ_BOOK`). `book_id` is the book
  item's id and `page` the page it opens at; the player does not need to own
  the book.

  Sent only to the invoking player. Without one the command does nothing and
  the script goes on, as in the reference.
  """
  @spec readbook(Ctx.t(), non_neg_integer(), non_neg_integer()) :: Ctx.t()
  def readbook(%Ctx{status: {:error, _}} = ctx, _book_id, _page), do: ctx
  def readbook(%Ctx{char_id: nil} = ctx, _book_id, _page), do: ctx

  def readbook(%Ctx{char_id: char_id} = ctx, book_id, page) do
    Broadcast.to_player(char_id, %ReadBook{book_id: book_id, page: page})
    ctx
  end

  @doc """
  Plays a one-shot sound effect for the invoking player (rAthena
  `soundeffect`, packet `ZC_SOUND`). `name` is the `.wav` filename played from
  the client's audio directory; `type` selects the playback source (`0` =
  `data/wav`).

  Sent only to the invoking player, so a detached ctx (no player to send to)
  is a silent no-op rather than a halt — a missing sound must never abort the
  surrounding script.
  """
  @spec soundeffect(Ctx.t(), String.t(), non_neg_integer()) :: Ctx.t()
  def soundeffect(%Ctx{status: {:error, _}} = ctx, _name, _type), do: ctx
  def soundeffect(%Ctx{char_id: nil} = ctx, _name, _type), do: ctx

  def soundeffect(%Ctx{char_id: char_id} = ctx, name, type) do
    Broadcast.to_player(char_id, %SoundEffect{name: name, type: type})
    ctx
  end

  @doc """
  Plays a one-shot sound effect for every player in view range of the origin
  unit (rAthena `soundeffectall "<file>",<type>`, the area-around form).
  `name` is the `.wav` filename; `type` selects the playback source (`0` =
  `data/wav`).

  The origin is the invoking player when one is attached, otherwise the NPC
  running the script, matching rAthena's rid-then-oid fallback. Purely cosmetic,
  so the context is returned unchanged and a detached ctx with no origin (no
  player and no `npc_gid`) is a silent no-op: a missing sound must never abort
  the surrounding script.
  """
  @spec soundeffectall(Ctx.t(), String.t(), non_neg_integer()) :: Ctx.t()
  def soundeffectall(%Ctx{status: {:error, _}} = ctx, _name, _type), do: ctx

  def soundeffectall(%Ctx{} = ctx, name, type) do
    packet = %SoundEffect{name: name, type: type}

    case origin_position(ctx) do
      {:ok, {:ok, {x, y, map_name}}} ->
        Broadcast.to_in_range(map_name, x, y, Config.view_range(), packet, [])

      _nowhere ->
        :ok
    end

    ctx
  end

  @doc """
  Plays a one-shot sound effect for every player on `map` (rAthena
  `soundeffectall "<file>",<type>,"<map>"`).

  As in the reference, the script still needs an origin unit (a player or the
  NPC) even though the recipients do not depend on it; without one it is a
  silent no-op.
  """
  @spec soundeffectall(Ctx.t(), String.t(), non_neg_integer(), String.t()) :: Ctx.t()
  def soundeffectall(%Ctx{status: {:error, _}} = ctx, _name, _type, _map), do: ctx

  def soundeffectall(%Ctx{} = ctx, name, type, map) do
    if origin_unit(ctx) != :error do
      map
      |> SpatialIndex.get_players_on_map()
      |> Broadcast.to_players(%SoundEffect{name: name, type: type})
    end

    ctx
  end

  @doc """
  Plays a one-shot sound effect for every player on `map` standing inside the
  inclusive rectangle `{x0, y0, x1, y1}` (rAthena
  `soundeffectall "<file>",<type>,"<map>",<x0>,<y0>,<x1>,<y1>`).
  Needs an origin unit like `soundeffectall/4`.
  """
  @spec soundeffectall(
          Ctx.t(),
          String.t(),
          non_neg_integer(),
          String.t(),
          {integer(), integer(), integer(), integer()}
        ) :: Ctx.t()
  def soundeffectall(%Ctx{status: {:error, _}} = ctx, _name, _type, _map, _area), do: ctx

  def soundeffectall(%Ctx{} = ctx, name, type, map, {x0, y0, x1, y1}) do
    if origin_unit(ctx) != :error do
      map
      |> SpatialIndex.get_players_in_area(x0, y0, x1, y1)
      |> Broadcast.to_players(%SoundEffect{name: name, type: type})
    end

    ctx
  end

  defp origin_unit(%Ctx{char_id: char_id}) when is_integer(char_id), do: {:ok, :player, char_id}
  defp origin_unit(%Ctx{npc_gid: gid}) when is_integer(gid), do: {:ok, :npc, gid}
  defp origin_unit(%Ctx{}), do: :error

  defp origin_position(ctx) do
    case origin_unit(ctx) do
      {:ok, :player, char_id} ->
        Ctx.on_player_node(ctx, SpatialIndex, :get_unit_position, [:player, char_id])

      {:ok, :npc, gid} ->
        {:ok, SpatialIndex.get_unit_position(:npc, gid)}

      :error ->
        :error
    end
  end

  @doc """
  Starts server-authoritative navigation toward a map coordinate or a map that
  spawns the requested monster. `flag` is the allowed-transport-services value
  (`0` none, `1` airship, `10` scroll, `100` kafra); `hide_window` suppresses
  the window when true. With `monster_id` set, the coordinates are ignored and
  every known spawn map becomes a routing candidate.

  Sent only to the invoking player, so a detached ctx (no player to send to) is
  a silent no-op rather than a halt — a missing navigation target must never
  abort the surrounding script. Routing starts asynchronously in the player's
  session, and the script continues immediately.
  """
  @spec navigateto(
          Ctx.t(),
          String.t(),
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          boolean(),
          non_neg_integer()
        ) :: Ctx.t()
  def navigateto(%Ctx{status: {:error, _}} = ctx, _map, _x, _y, _flag, _hide_window, _monster_id),
    do: ctx

  def navigateto(%Ctx{char_id: nil} = ctx, _map, _x, _y, _flag, _hide_window, _monster_id),
    do: ctx

  def navigateto(%Ctx{} = ctx, map, x, y, flag, hide_window, monster_id) do
    target = navigation_target(map, x, y, monster_id)
    session_pid = ctx.session_pid || self()

    PlayerSession.start_navigation(session_pid, target,
      flag: flag,
      hide_window: hide_window
    )

    ctx
  end

  defp navigation_target(_map, _x, _y, monster_id) when monster_id > 0,
    do: {:monster, monster_id}

  defp navigation_target(map, 0, 0, _monster_id), do: {:map, map}
  defp navigation_target(map, x, y, _monster_id), do: {:coord, map, x, y}

  @doc """
  Shows an emote bubble over the NPC running the script (rAthena `emotion`,
  self-anchored form).

  Purely cosmetic, so the context is returned unchanged and a detached ctx (no
  `npc_gid` to originate the emote from) is a silent no-op rather than a halt —
  a missing emote bubble must never abort the surrounding script.
  """
  @spec emotion(Ctx.t(), atom() | integer()) :: Ctx.t()
  def emotion(%Ctx{status: {:error, _}} = ctx, _emote), do: ctx

  def emotion(%Ctx{} = ctx, emote) when is_integer(emote) and (emote < 0 or emote >= @et_max),
    do: Ctx.fail(ctx, :emotion, {:unknown_emotion, emote})

  def emotion(%Ctx{npc_gid: nil} = ctx, _emote), do: ctx

  def emotion(%Ctx{npc_gid: gid} = ctx, emote) do
    Emote.show({:npc, gid}, emote)
    ctx
  end

  @doc """
  Shows an emote bubble over the unit `target_id` (rAthena `emotion
  <emote>, <target_id>`), which is how a script makes another NPC or a player
  emote — usually with a `getnpcid/2` id.

  The attached player emotes on the node where they are now. Any other id is
  resolved through this node's `UnitRegistry`; an id that no registered unit owns
  is treated as an NPC placement, since placed NPCs are not units. Like the
  self-anchored form this is cosmetic and best-effort: an unknown target sends
  nothing and never halts the script.
  """
  @spec emotion(Ctx.t(), atom() | integer(), non_neg_integer()) :: Ctx.t()
  def emotion(%Ctx{status: {:error, _}} = ctx, _emote, _target_id), do: ctx

  def emotion(%Ctx{} = ctx, emote, _target_id)
      when is_integer(emote) and (emote < 0 or emote >= @et_max),
      do: Ctx.fail(ctx, :emotion, {:unknown_emotion, emote})

  def emotion(%Ctx{char_id: target_id} = ctx, emote, target_id) when is_integer(target_id) do
    _ = Ctx.on_player_node(ctx, Emote, :show, [{:player, target_id}, emote])
    ctx
  end

  def emotion(%Ctx{} = ctx, emote, target_id) when is_integer(target_id) do
    case UnitRegistry.unit_type_for(target_id) do
      {:ok, unit_type} -> Emote.show({unit_type, target_id}, emote)
      {:error, :not_found} -> Emote.show({:npc, target_id}, emote)
    end

    ctx
  end

  @doc """
  Unequips every item the invoking player has equipped (rAthena `nude`) through
  the session seam, sending each takeoff ack, recomputing stats, and
  broadcasting the appearance changes. Returns the context unchanged when
  nothing is equipped. Halts `:no_player` on a detached ctx.
  """
  @spec nude(Ctx.t()) :: Ctx.t()
  def nude(%Ctx{status: {:error, _}} = ctx), do: ctx
  def nude(%Ctx{} = ctx), do: apply_op(ctx, {:nude})
end
