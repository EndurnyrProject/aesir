defmodule Aesir.ZoneServer.Npc.Warp do
  @moduledoc """
  Static NPC warp placement (map teleporter).

  A warp renders to the client as an NPC unit and fires when a player steps
  into (or spawns onto) its `xs`/`ys` trigger area — a `(2*xs+1) x (2*ys+1)`
  square centred on `(x, y)`. `xs`/`ys` are half-width/half-height radii,
  matching the rAthena convention also used by `Mmo.MobManagement.MobSpawn`.

  A concealed player (Hiding, Cloaking, Chase Walk) only triggers a warp whose
  `trigger_on_hidden` is set (a `warp2` portal).

  `state` is the view state the warp starts in, its `warp(<STATE>)` flag, or
  `nil` for a visible warp (see `t:Aesir.ZoneServer.Npc.Placement.state/0`).
  Script commands change it from there through `Aesir.ZoneServer.Npc.Session`,
  keyed by the warp's gid (`Warp.Registry.entity_id/1`).
  """

  use TypedStruct

  alias Aesir.ZoneServer.Npc.Placement

  @typedoc "A warp's trigger area, landing cell, display, concealment policy and starting state."
  typedstruct enforce: true do
    field :id, String.t()
    field :gid, non_neg_integer() | nil, default: nil
    field :move_name, String.t() | nil, default: nil
    field :dir, non_neg_integer(), default: 0
    field :map, String.t()
    field :to_map, String.t()
    field :x, non_neg_integer()
    field :y, non_neg_integer()
    field :xs, non_neg_integer(), default: 0
    field :ys, non_neg_integer(), default: 0
    field :to_x, non_neg_integer()
    field :to_y, non_neg_integer()
    field :sprite, non_neg_integer(), default: 0
    field :name, String.t(), default: ""
    field :trigger_on_hidden, boolean(), default: false
    field :state, Placement.state() | nil, default: nil
  end
end

defmodule Aesir.ZoneServer.Npc.Warp.Registry do
  @moduledoc """
  Pure-function predicates over lists of `Warp.t()`.

  State-free: callers pass the warp list explicitly (e.g. the per-map list
  returned by `Npc.Warps.for_map/1`). `hit?/3` answers "does this cell fall
  inside any warp's trigger area?".
  """

  alias Aesir.ZoneServer.Npc.Warp

  # Reserved high gid range for static warp entities. Mob `instance_id`s are
  # allocated in 2..1_999_999 (see `Map.Coordinator.generate_mob_instance_id/0`)
  # and player `character_id`s are DB auto-increment PKs starting at 1; this
  # base sits well above both and never collides with either. `:erlang.phash2/1`
  # is platform-independent (stable across runs and nodes) and yields 0..2^27-1,
  # keeping warp gids within `uint32` (the `UnitSpawn.gid` width, aesir.proto:310).
  @warp_entity_id_base 0x4000_0000

  @doc """
  Returns `true` when `(x, y)` falls inside `warp`'s `xs`/`ys` trigger area.
  """
  @spec cell_in_area?(Warp.t(), integer(), integer()) :: boolean()
  def cell_in_area?(%Warp{} = warp, x, y) do
    x in (warp.x - warp.xs)..(warp.x + warp.xs) and
      y in (warp.y - warp.ys)..(warp.y + warp.ys)
  end

  @doc """
  Returns the first `Warp` whose area contains `(x, y)`, or `nil` if none do.
  """
  @spec hit?([Warp.t()], integer(), integer()) :: Warp.t() | nil
  def hit?(warps, x, y) when is_list(warps) do
    Enum.find(warps, &cell_in_area?(&1, x, y))
  end

  @doc """
  Derives a stable synthetic `gid` for a warp placement.

  Warp entities are static (no process, no `UnitRegistry` entry), so the gid is
  a deterministic function of the placement: `@warp_entity_id_base` plus a
  platform-independent `:erlang.phash2` of `{map, x, y}`. The same warp always
  resolves to the same gid across runs and nodes, and the reserved base keeps
  it disjoint from player `character_id`s and mob `instance_id`s.
  """
  @spec entity_id(Warp.t()) :: non_neg_integer()
  def entity_id(%Warp{gid: gid}) when is_integer(gid), do: gid

  def entity_id(%Warp{} = warp) do
    @warp_entity_id_base + :erlang.phash2({warp.map, warp.x, warp.y})
  end
end
