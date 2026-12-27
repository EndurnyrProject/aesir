defmodule Aesir.ZoneServer.Npc.Tomb do
  @moduledoc """
  The tombstones standing where boss monsters died.

  A tomb is an NPC without a script: it has the view of any other NPC, and a
  click shows who died, when and by whose hand without holding the player in a
  dialog (`dialog/1`). Unlike a static placement it comes and goes at runtime,
  so it is kept out of the boot-time index of `Npc.Registry`, which reads tombs
  through `fetch/1` and `for_map/1`.

  Tombs live in the `Aesir.ZoneServer.Npc.TombRegistry` process registry,
  owned by the process that placed them, the map's coordinator: only that
  process can take them away, and they disappear with it.

  A tomb is on the map from the moment it is placed: whoever walks into view
  sees it, can click it, and cannot open a stall or a chat room next to it. The
  players already in view are only told by `reveal/1`.
  """

  alias Aesir.Commons.Models.BossRespawn
  alias Aesir.Net.NpcDialog
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Npc.Packets
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Unit.Broadcast

  @registry Aesir.ZoneServer.Npc.TombRegistry
  @sprite 565

  @doc "Places the tomb of `row` and shows it to the players in view, returning its unit id."
  @spec show(BossRespawn.t()) :: non_neg_integer()
  def show(%BossRespawn{} = row) do
    gid = place(row)
    :ok = reveal(gid)
    gid
  end

  @doc """
  Places the tomb of `row` on its map, returning its unit id. The calling
  process owns it. Nothing is sent to the players in view (`reveal/1`).
  """
  @spec place(BossRespawn.t()) :: non_neg_integer()
  def place(%BossRespawn{} = row), do: place(row, 0)

  # The unit id is a hash of the placement, so a taken one is hashed again.
  defp place(row, attempt) do
    placement = placement(row, attempt)
    gid = NpcRegistry.entity_id(placement)

    with :error <- NpcRegistry.module_for_unit(gid),
         {:ok, _owner} <- Registry.register(tombs(), gid, {row.map_name, placement, row}) do
      gid
    else
      _taken -> place(row, attempt + 1)
    end
  end

  @doc "Shows the tomb `gid` to the players in view. Does nothing once it is gone."
  @spec reveal(non_neg_integer()) :: :ok
  def reveal(gid) do
    case fetch(gid) do
      {:ok, {_module, placement} = entry} -> broadcast(placement, Packets.spawn_packet(entry))
      :error -> :ok
    end
  end

  @doc """
  Takes the tomb `gid` away and off the screen of the players in view. Must be
  called by the process that placed it. Does nothing once it is gone.
  """
  @spec hide(non_neg_integer()) :: :ok
  def hide(gid) do
    case fetch(gid) do
      {:ok, {_module, placement}} ->
        :ok = Registry.unregister(tombs(), gid)
        broadcast(placement, Packets.vanish_packet(gid))

      :error ->
        :ok
    end
  end

  @doc "Returns the tomb `gid` as an NPC entry, or `:error` if there is none."
  @spec fetch(non_neg_integer()) :: {:ok, NpcRegistry.entry()} | :error
  def fetch(gid) do
    case Registry.lookup(tombs(), gid) do
      [{_owner, {_map, placement, _row}}] -> {:ok, {__MODULE__, placement}}
      [] -> :error
    end
  end

  @doc "Returns the tombs on `map` as NPC entries."
  @spec for_map(String.t() | nil) :: [NpcRegistry.entry()]
  def for_map(map) do
    Registry.select(tombs(), [{{:_, :_, {map, :"$1", :_}}, [], [{{__MODULE__, :"$1"}}]}])
  end

  @doc """
  Builds the window a click on the tomb `gid` opens, or `:error` if it is gone.
  The time of death is in the server's local time.
  """
  @spec dialog(non_neg_integer()) :: {:ok, NpcDialog.t()} | :error
  def dialog(gid) do
    case Registry.lookup(tombs(), gid) do
      [{_owner, {_map, _placement, row}}] ->
        {:ok, %NpcDialog{npc_id: gid, text: text(row), expect: :CLOSE, options: []}}

      [] ->
        :error
    end
  end

  defp text(row) do
    Enum.join(
      [
        "[ ^EE0000#{row.tomb_mob}^000000 ]",
        "Has met its demise",
        "Time of death : ^EE0000#{local_time(row.killed_at)}^000000",
        "Defeated by",
        "[^EE0000#{row.tomb_killer || "Unknown"}^000000]"
      ],
      "\n"
    )
  end

  defp local_time(killed_at) do
    killed_at
    |> DateTime.to_unix()
    |> :calendar.system_time_to_local_time(:second)
    |> NaiveDateTime.from_erl!()
    |> Calendar.strftime("%H:%M")
  end

  defp placement(row, attempt) do
    %Placement{
      map: row.map_name,
      x: row.tomb_x,
      y: row.tomb_y,
      dir: row.tomb_dir,
      sprite: @sprite,
      name: "Tomb",
      unique_name: "Tomb##{row.tomb_mob}#{DateTime.to_unix(row.killed_at)}-#{attempt}"
    }
  end

  defp broadcast(%Placement{map: map, x: x, y: y}, packet),
    do: Broadcast.to_in_range(map, x, y, Config.view_range(), packet)

  defp tombs, do: ProcessTree.get({@registry, :server}) || @registry
end
